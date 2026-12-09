// FL Studio apps on this Mac: finding them, their build and engine hash, and which one Fruity Mods starts.
import Foundation

/// An FL Studio app on this Mac. Only its Info.plist and its engine's hash are read; FL is never changed.
public struct FLApp: Equatable {
    public static let bundleID = "com.image-line.flstudio"
    /// The app, its CFBundleVersion ("26.2.0.5708") and the sha256 of its engine, `Contents/Libs/FLEngine_x64.dylib`.
    public let url: URL, build: String, engineSHA256: String

    public init(url: URL, build: String, engineSHA256: String) { self.url = url; self.build = build; self.engineSHA256 = engineSHA256 }

    /// nil when the folder isn't an FL Studio app (bundle id and engine both checked).
    public init?(url: URL) {
        let engine = url.appendingPathComponent("Contents/Libs/FLEngine_x64.dylib")
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Self.bundleID,
              FileManager.default.fileExists(atPath: engine.path),
              let hash = Self.engineHash(engine) else { return nil }
        self.url = url
        build = info["CFBundleVersion"] as? String ?? "?"
        engineSHA256 = hash
    }

    /// FL Studio apps named `FL Studio*.app` in the search folders and whatever Spotlight knows by FL's bundle id, each
    /// once by its real path, in that order.
    public static func find(searchDirs: [URL], spotlight: () -> [URL]) -> [FLApp] {
        var candidates: [URL] = []
        for dir in searchDirs {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            candidates += names.filter { $0.hasPrefix("FL Studio") && $0.hasSuffix(".app") }.sorted().map { dir.appendingPathComponent($0) }
        }
        candidates += spotlight()
        var seen = Set<String>(), apps: [FLApp] = []
        for url in candidates {
            let real = url.resolvingSymlinksInPath().standardizedFileURL
            guard seen.insert(real.path).inserted, let app = FLApp(url: real) else { continue }
            apps.append(app)
        }
        return apps
    }

    /// Spotlight's FL Studio apps (mdfind); empty when Spotlight is off.
    public static func spotlight() -> [URL] {
        let out = runTool("/usr/bin/mdfind", ["kMDItemCFBundleIdentifier == '\(bundleID)'"]) ?? ""
        return out.split(separator: "\n").map { URL(fileURLWithPath: String($0), isDirectory: true) }
    }

    /// The release supports this FL when it lists the build with this engine's hash.
    public func supported(by platform: PlatformInfo) -> Bool {
        platform.flBuilds.contains { $0.build == build && $0.engineSHA256 == engineSHA256 }
    }

    /// Why this FL isn't supported, in the user's words; nil when it is.
    public func unsupportedReason(_ platform: PlatformInfo) -> String? {
        if supported(by: platform) { return nil }
        if platform.flBuilds.contains(where: { $0.build == build }) {
            return "FL Studio \(build) is supported, but this copy's engine isn't the one Fruity Mods was made for"
        }
        return "FL Studio \(build) isn't supported by this Fruity Mods"
    }

    /// The FL Studio to start: the one chosen in Settings while it is still an FL app, else the first supported one,
    /// else the first found.
    public static func choose(preferred: String?, found: [FLApp], platform: PlatformInfo?) -> FLApp? {
        if let preferred, !preferred.isEmpty {
            let real = URL(fileURLWithPath: preferred).resolvingSymlinksInPath().standardizedFileURL
            if let hit = found.first(where: { $0.url.path == real.path }) ?? FLApp(url: real) { return hit }
        }
        if let platform, let ok = found.first(where: { $0.supported(by: platform) }) { return ok }
        return found.first
    }

    /// FL's major version (26 for 26.2.0.5708), 0 when the build doesn't say.
    public var major: Int { Int(build.split(separator: ".").first ?? "") ?? 0 }
    /// The app's name without ".app".
    public var name: String { url.deletingPathExtension().lastPathComponent }

    // Engine hashes are cached for the life of the process, keyed by path, size and modification date: FL's engine is
    // about 100 MB. An engine swapped in with the same size and date would keep the previous hash.
    private static let cache = NSCache<NSString, NSString>()
    private static func engineHash(_ engine: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: engine.path) else { return nil }
        let key = "\(engine.path)|\(attrs[.size] ?? 0)|\((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit as String }
        guard let hash = try? sha256(file: engine) else { return nil }
        cache.setObject(hash as NSString, forKey: key)
        return hash
    }
}

/// Runs a tool and returns its standard output; nil when it couldn't start or failed.
func runTool(_ path: String, _ args: [String], env: [String: String]? = nil) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    if let env { p.environment = env }
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}
