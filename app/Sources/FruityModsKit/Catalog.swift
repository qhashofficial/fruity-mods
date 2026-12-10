// Releases: a release's catalog.json, fetching its files from a local build folder or from GitHub with their sha256
// checked, what needs an update, and putting a new app in place.
import Foundation

/// `catalog.json` of a release or a local build folder.
public struct Catalog: Codable, Equatable {
    /// The app's release: its zip (`url`, relative to the catalog or an absolute https URL) and the zip's sha256, with
    /// the version, the API and the FL builds of the platform inside.
    public struct AppEntry: Codable, Equatable {
        public var version, commit, macosMin, abi, url, sha256: String
        public var flBuilds: [FLBuild]
        public var size: Int
        enum CodingKeys: String, CodingKey { case version, commit, abi, url, sha256, size, macosMin = "macos_min", flBuilds = "fl_builds" }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decode(String.self, forKey: .version)
            commit = try c.decodeIfPresent(String.self, forKey: .commit) ?? ""
            macosMin = try c.decodeIfPresent(String.self, forKey: .macosMin) ?? "13.0"
            abi = try c.decodeIfPresent(String.self, forKey: .abi) ?? ""
            url = try c.decode(String.self, forKey: .url)
            sha256 = try c.decode(String.self, forKey: .sha256)
            flBuilds = try c.decodeIfPresent([FLBuild].self, forKey: .flBuilds) ?? []
            size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        }
    }
    /// A mod the release offers; one that isn't bundled names its zip in `url` and `sha256`. `channel` is its
    /// manifest's (`nightly`: still in development).
    public struct ModEntry: Codable, Equatable, Identifiable {
        public var id, name, version: String
        public var description, author, api, url, sha256, source, channel: String?
        public var flBuilds, capabilities: [String]?
        enum CodingKeys: String, CodingKey { case id, name, version, description, author, api, url, sha256, source, channel, capabilities, flBuilds = "fl_builds" }
        /// Shipped inside the app (first-party): installed from the bundle, updated with the app.
        public var bundled: Bool { source == "bundled" }
    }
    /// The file's format, 1.
    public var catalog: Int
    /// When the catalog was made, ISO 8601 in UTC.
    public var updated: String
    public var app: AppEntry
    public var mods: [ModEntry]

    /// Reads a catalog file; throws when it is missing or doesn't decode.
    public static func read(_ url: URL) throws -> Catalog { try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)) }
}

/// Gets a release file by its name in the catalog (relative to the catalog, or an absolute https URL).
public protocol Fetcher {
    /// Puts the file into `folder` and returns its path; throws when it can't.
    func fetch(_ name: String, to folder: URL) throws -> URL
}

/// Why a release file couldn't be fetched, in the user's words.
public enum FetchError: Error, Equatable, LocalizedError {
    case missing(String), http(Int, String), hashMismatch(String)
    public var errorDescription: String? {
        switch self {
        case .missing(let name): return "\(name) isn't in the update folder"
        case .http(let status, let name): return "downloading \(name) failed (HTTP \(status))"
        case .hashMismatch(let name): return "\(name) doesn't match its sha256: download it again"
        }
    }
}

/// The Local build channel: a folder holding `catalog.json` (`dist/` of a checkout).
public struct LocalFetcher: Fetcher {
    let folder: URL
    public init(folder: URL) { self.folder = folder }
    public func fetch(_ name: String, to destination: URL) throws -> URL {
        let source = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: source.path) else { throw FetchError.missing(name) }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let target = destination.appendingPathComponent(source.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: source, to: target)
        return target
    }
}

/// The Stable channel: the latest GitHub release over HTTPS. A private repository answers 401 or 404 there: then the
/// `gh` CLI downloads the file with its own sign-in.
public struct GitHubFetcher: Fetcher {
    let repo: String, http: (URL, URL) throws -> Int, gh: ([String]) throws -> Void
    /// `http` downloads a URL to a file and returns the HTTP status (`download`); `gh` runs the gh CLI with the
    /// arguments given.
    public init(repo: String, http: @escaping (URL, URL) throws -> Int, gh: @escaping ([String]) throws -> Void) {
        self.repo = repo; self.http = http; self.gh = gh
    }
    public func fetch(_ name: String, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let absolute = name.hasPrefix("https://")
        let remote = absolute ? URL(string: name)! : URL(string: "https://github.com/\(repo)/releases/latest/download/\(name)")!
        let target = folder.appendingPathComponent(remote.lastPathComponent)
        let status = try http(remote, target)
        if status == 200 { return target }
        guard !absolute, status == 401 || status == 404 else { throw FetchError.http(status, name) }
        try gh(["release", "download", "--repo", repo, "--pattern", name, "--dir", folder.path, "--clobber"])
        guard FileManager.default.fileExists(atPath: target.path) else { throw FetchError.missing(name) }
        return target
    }

    /// A plain download to a file; the HTTP status.
    public static func download(_ remote: URL, to file: URL) throws -> Int {
        var request = URLRequest(url: remote)
        request.setValue("FruityMods", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var result: Result<Int, Error> = .success(0)
        URLSession.shared.downloadTask(with: request) { temp, response, error in
            defer { done.signal() }
            if let error { result = .failure(error); return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200, let temp {
                try? FileManager.default.removeItem(at: file)
                do { try FileManager.default.moveItem(at: temp, to: file) } catch { result = .failure(error); return }
            }
            result = .success(status)
        }.resume()
        done.wait()
        return try result.get()
    }
}

/// Update checks: verified downloads, what is newer, and putting a new app in place.
public enum Updates {
    public static func sha256(_ file: URL) throws -> String { try FruityModsKit.sha256(file: file) }

    /// Fetches a file and checks it against its sha256.
    public static func fetchVerified(_ fetcher: Fetcher, name: String, sha256 expected: String, to folder: URL) throws -> URL {
        let file = try fetcher.fetch(name, to: folder)
        guard try sha256(file) == expected.lowercased() else {
            try? FileManager.default.removeItem(at: file)
            throw FetchError.hashMismatch(name)
        }
        return file
    }

    /// `"app"` when the catalog's app differs from the installed one (by sha256: the version alone says nothing),
    /// then the downloaded mods whose sha256 differs. Bundled mods come with the app.
    public static func available(catalog: Catalog, installedAppSHA: String?, installed: [String: String]) -> [String] {
        var out: [String] = []
        if catalog.app.sha256 != installedAppSHA { out.append("app") }
        for mod in catalog.mods where !mod.bundled {
            if let have = installed[mod.id], let sha = mod.sha256, have != sha { out.append(mod.id) }
        }
        return out
    }

    /// Puts a new app bundle in place of `app`: the new one is copied beside it first, so a missing or broken source
    /// leaves the old app as it was.
    public static func replaceApp(with unpacked: URL, at app: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: unpacked.appendingPathComponent("Contents/Info.plist").path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: unpacked.path])
        }
        let staging = app.deletingLastPathComponent().appendingPathComponent(".\(app.lastPathComponent).new")
        try? fm.removeItem(at: staging)
        try fm.copyItem(at: unpacked, to: staging)
        if fm.fileExists(atPath: app.path) {
            _ = try fm.replaceItemAt(app, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: app)
        }
    }
}
