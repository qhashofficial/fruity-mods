// The platform and the mods in the support folder: installing, removing, switching, refreshing from the app's bundle,
// and the gate's answer for each mod.
import Foundation

/// An installed mod, its switch and the gate's answer.
public struct InstalledMod: Equatable {
    public let manifest: Manifest
    public let enabled: Bool
    /// The gate's reason when FL would not load it; nil: it loads.
    public let refusal: String?
    public init(manifest: Manifest, enabled: Bool, refusal: String?) { self.manifest = manifest; self.enabled = enabled; self.refusal = refusal }
}

/// Why a library change was refused, in the user's words.
public enum LibraryError: Error, LocalizedError, Equatable {
    case notInBundle(String), wrongID(expected: String, found: String), noManifest(String), notInstalled(String), invalidID(String)
    /// A mod still in development, by name, asked for without --nightly while Nightly mods is off.
    case nightly(String)
    public var errorDescription: String? {
        switch self {
        case .invalidID(let id): return "\(id.isEmpty ? "an empty name" : id) isn't a mod id (lowercase letters, digits and _, 2 to 24)"
        case .notInBundle(let id): return "this Fruity Mods doesn't hold the mod \(id)"
        case .wrongID(let expected, let found): return "the folder holds the mod \(found), not \(expected)"
        case .noManifest(let path): return "no readable mod.json or platform.json in \(path)"
        case .notInstalled(let id): return "\(id) isn't installed"
        case .nightly(let name): return "\(name) is a nightly mod, still in development: add --nightly, or turn on Nightly mods in the app's Settings"
        }
    }
}

/// Mods still in development: `"channel": "nightly"` in mod.json. The app offers them for install only while Nightly
/// mods is on; one already installed stays installed, loads and keeps its updates whatever the setting.
public enum Nightly {
    /// Nightly mods in settings.json; off while absent.
    public static let key = "app.nightly"

    /// Whether Nightly mods is on.
    public static func on(_ settings: [String: JSONValue]) -> Bool { settings[key]?.bool ?? false }

    /// The mods Library offers to install: `bundled` without the installed ones, and without nightly ones unless `on`.
    public static func offered(_ bundled: [Manifest], installed: Set<String>, on: Bool) -> [Manifest] {
        bundled.filter { !installed.contains($0.id) && (on || !$0.nightly) }
    }
}

/// The platform and the mods in the support folder, and the copies inside the app's bundle.
public struct Library {
    public let paths: Paths
    /// The app's Resources: `platform/` and `mods/<id>/`.
    public let bundle: URL
    /// How many earlier copies of each component `backups/` keeps.
    public static let backupsKept = 3

    public init(paths: Paths, bundle: URL) { self.paths = paths; self.bundle = bundle }

    /// The installed platform's platform.json; nil when it isn't installed.
    public var platformInfo: PlatformInfo? { try? PlatformInfo.read(paths.platformManifest) }
    /// The bundle's platform.json.
    public var bundledPlatformInfo: PlatformInfo? { try? PlatformInfo.read(bundle.appendingPathComponent("platform/platform.json")) }

    /// The mods inside the app's bundle, in load order.
    public func bundled() -> [Manifest] {
        subfolders(bundle.appendingPathComponent("mods")).compactMap { try? Manifest.read($0.appendingPathComponent("mod.json")) }
            .sorted { ($0.loadOrder, $0.id) < ($1.loadOrder, $1.id) }
    }

    /// The ids turned off (`mods.disabled` in settings.json).
    public var disabled: [String] { SettingsStore(file: paths.settingsFile).all()["mods.disabled"]?.array?.compactMap(\.string) ?? [] }

    /// Installed mods in load order, each with the gate's answer for the platform installed and the given FL build.
    public func installed(flBuild: String?) -> [InstalledMod] {
        let disabled = self.disabled
        let platform = platformInfo ?? bundledPlatformInfo
        var found: [(folder: String, object: [String: JSONValue]?, refusal: String?, manifest: Manifest)] = []
        for dir in subfolders(paths.mods) {
            let folder = dir.lastPathComponent
            let read = readManifestObject(dir.appendingPathComponent("mod.json"))
            let manifest = (try? Manifest.read(dir.appendingPathComponent("mod.json"))) ?? Manifest(id: folder, name: folder, version: "?")
            found.append((folder, read.object, read.refusal, manifest))
        }
        func refusal(_ f: (folder: String, object: [String: JSONValue]?, refusal: String?, manifest: Manifest), _ loaded: Set<String>) -> String? {
            if let r = f.refusal { return r }
            guard let platform else { return disabled.contains(f.folder) ? "turned off" : "the Fruity Mods platform isn't installed" }
            return gateRefusal(manifest: f.object, folder: f.folder, flBuild: flBuild ?? "", disabled: disabled, loaded: loaded,
                               platformVersion: platform.version, abi: platform.abi, internalABI: platform.internalABI)
        }
        // The gate without `depends` first, then the dependencies to a fixed point, the way the loader orders the mods.
        let all = Set(found.map(\.folder))
        let passing = found.filter { refusal($0, all) == nil }
        var loaded = Set<String>(), changed = true
        while changed {
            changed = false
            for f in passing where !loaded.contains(f.folder) && Set(f.manifest.depends ?? []).isSubset(of: loaded) {
                loaded.insert(f.folder); changed = true
            }
        }
        return found.sorted { ($0.manifest.loadOrder, $0.folder) < ($1.manifest.loadOrder, $1.folder) }.map { f in
            InstalledMod(manifest: f.manifest, enabled: !disabled.contains(f.folder),
                         refusal: refusal(f, all) ?? (loaded.contains(f.folder) ? nil : refusal(f, loaded)))
        }
    }

    /// Installs the bundle's platform; the copy it replaces goes to `backups/`.
    public func installPlatform() throws {
        let source = bundle.appendingPathComponent("platform")
        guard let info = try? PlatformInfo.read(source.appendingPathComponent("platform.json")) else {
            throw LibraryError.noManifest(source.path)
        }
        try place(source, at: paths.platform, component: "platform", oldVersion: platformInfo?.version)
        try record("platform", version: info.version, commit: info.commit, folder: paths.platform, source: "bundled")
    }

    /// The gate's rule for a mod id: it becomes a folder name under `mods/`, never a path.
    public static func checkID(_ id: String) throws {
        if id.range(of: "^[a-z][a-z0-9_]{1,23}$", options: .regularExpression) == nil { throw LibraryError.invalidID(id) }
    }

    /// Installs a mod from a folder holding its `mod.json`, or from the bundle (nil).
    public func install(_ id: String, from folder: URL? = nil) throws {
        try Self.checkID(id)
        let source = folder ?? bundle.appendingPathComponent("mods/\(id)")
        guard FileManager.default.fileExists(atPath: source.path) else { throw LibraryError.notInBundle(id) }
        guard let manifest = try? Manifest.read(source.appendingPathComponent("mod.json")) else { throw LibraryError.noManifest(source.path) }
        guard manifest.id == id else { throw LibraryError.wrongID(expected: id, found: manifest.id) }
        let target = paths.mods.appendingPathComponent(id)
        try place(source, at: target, component: id, oldVersion: (try? Manifest.read(target.appendingPathComponent("mod.json")))?.version)
        try record(id, version: manifest.version, commit: manifest.commit ?? "", folder: target, source: folder == nil ? "bundled" : folder!.path)
    }

    /// Refuses a new install of a nightly mod unless `nightly` (the command line's --nightly) or Nightly mods is on.
    /// An installed mod passes, so it keeps its updates. The manifest read is the one in `folder`, else the bundle's;
    /// without one it passes and `install` says why.
    public func checkNightly(_ id: String, from folder: URL? = nil, nightly: Bool) throws {
        try Self.checkID(id)
        guard !nightly, !Nightly.on(SettingsStore(file: paths.settingsFile).all()),
              !FileManager.default.fileExists(atPath: paths.mods.appendingPathComponent(id).path),
              let manifest = try? Manifest.read((folder ?? bundle.appendingPathComponent("mods/\(id)")).appendingPathComponent("mod.json")),
              manifest.nightly else { return }
        throw LibraryError.nightly(manifest.name)
    }

    /// Removes an installed mod and its record. Its settings and its data folder stay.
    public func remove(_ id: String) throws {
        try Self.checkID(id)
        let target = paths.mods.appendingPathComponent(id)
        guard FileManager.default.fileExists(atPath: target.path) else { throw LibraryError.notInstalled(id) }
        try FileManager.default.removeItem(at: target)
        try updateInstalled { $0["mods"] = .object(($0["mods"]?.object ?? [:]).filter { $0.key != id }) }
    }

    /// Turns a mod on or off (`mods.disabled`); FL applies it at its next start.
    public func setEnabled(_ id: String, _ on: Bool) throws {
        try Self.checkID(id)
        try SettingsStore(file: paths.settingsFile).update("mods.disabled") { now in
            var list = (now?.array?.compactMap(\.string) ?? []).filter { $0 != id }
            if !on { list.append(id) }
            return .array(list.map(JSONValue.string))
        }
    }

    /// Brings the platform (installed or not) and every installed mod the bundle also holds up to the bundle's copy
    /// when their files differ. Returns what it replaced, the platform first.
    public func refreshFromBundle() throws -> [String] {
        var refreshed: [String] = []
        let source = bundle.appendingPathComponent("platform")
        if FileManager.default.fileExists(atPath: source.appendingPathComponent("platform.json").path),
           try !FileManager.default.fileExists(atPath: paths.platform.path) || sha256(folder: source) != sha256(folder: paths.platform) {
            try installPlatform()
            refreshed.append("platform")
        }
        for dir in subfolders(paths.mods) {
            let id = dir.lastPathComponent, bundled = bundle.appendingPathComponent("mods/\(id)")
            guard FileManager.default.fileExists(atPath: bundled.path), try sha256(folder: bundled) != sha256(folder: dir) else { continue }
            try install(id)
            refreshed.append(id)
        }
        return refreshed
    }

    /// Every declared setting's default, as `key` or `shortcuts/<command>`: the platform's rows and every installed or
    /// bundled mod's (the platform keys them the same way).
    public func settingDefaults() -> [String: JSONValue] {
        let manifests = bundled() + subfolders(paths.mods).compactMap { try? Manifest.read($0.appendingPathComponent("mod.json")) }
        let rows = ((platformInfo ?? bundledPlatformInfo)?.settings ?? []) + manifests.flatMap { $0.settings ?? [] }
        var out: [String: JSONValue] = [:]
        for row in rows where !["section", "action"].contains(row.type) {
            if let key = row.type == "shortcut" ? row.command.map({ "shortcuts/\($0)" }) : row.key, let value = row.default { out[key] = value }
        }
        return out
    }

    /// `state/installed.json`: `{"platform": {…}, "mods": {"<id>": {…}}, "migrated_from": …}`.
    public func installedRecord() -> [String: JSONValue] { (try? JSONValue.read(paths.installedFile))?.object ?? [:] }

    /// Sets one top-level entry of `installed.json` (the app's release).
    public func setRecord(_ key: String, _ value: JSONValue) throws { try updateInstalled { $0[key] = value } }

    /// Reads `installed.json`, applies `change` and writes it back.
    func updateInstalled(_ change: (inout [String: JSONValue]) -> Void) throws {
        var record = installedRecord()
        change(&record)
        try writeJSON(.object(record), to: paths.installedFile)
    }

    private func record(_ component: String, version: String, commit: String, folder: URL, source: String) throws {
        let entry: JSONValue = .object(["version": .string(version), "commit": .string(commit), "sha256": .string(try sha256(folder: folder)),
                                        "source": .string(source), "installed_at": .string(ISO8601DateFormatter().string(from: Date()))])
        try updateInstalled { r in
            if component == "platform" { r["platform"] = entry } else {
                var mods = r["mods"]?.object ?? [:]
                mods[component] = entry
                r["mods"] = .object(mods)
            }
        }
    }

    /// Copies `source` beside `target`, then renames it over: a running FL keeps the files it mapped. The previous
    /// copy goes to `backups/<component>-<version>-<date>/`, three kept per component.
    private func place(_ source: URL, at target: URL, component: String, oldVersion: String?) throws {
        let fm = FileManager.default
        let staging = target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".staging")
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: staging)
        try fm.copyItem(at: source, to: staging)
        if fm.fileExists(atPath: target.path) {
            try fm.createDirectory(at: paths.backups, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            let base = "\(component)-\(oldVersion ?? "unknown")-\(f.string(from: Date()))"
            var name = base, n = 1
            while fm.fileExists(atPath: paths.backups.appendingPathComponent(name).path) { name = "\(base)-\(n)"; n += 1 }
            try fm.moveItem(at: target, to: paths.backups.appendingPathComponent(name))
            pruneBackups(component)
        }
        try fm.moveItem(at: staging, to: target)
    }

    /// The backups of one component, oldest first.
    public func backups(of component: String) -> [URL] {
        let stamp = try! NSRegularExpression(pattern: "\\d{8}-\\d{6}(-\\d+)?$")
        func key(_ name: String) -> String {
            guard let m = stamp.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)), let r = Range(m.range, in: name) else { return name }
            let s = String(name[r])
            return s.count == 15 ? s + "-0" : s   // the first of a second before its "-1", "-2"
        }
        return subfolders(paths.backups).filter { $0.lastPathComponent.hasPrefix(component + "-") }
            .sorted { key($0.lastPathComponent) < key($1.lastPathComponent) }
    }

    private func pruneBackups(_ component: String) {
        let list = backups(of: component)
        for old in list.dropLast(Self.backupsKept) { try? FileManager.default.removeItem(at: old) }
    }
}

/// The folders inside `dir`, without hidden ones and staging copies.
func subfolders(_ dir: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.filter { !$0.hasPrefix(".") && !$0.hasSuffix(".staging") }.sorted().map { dir.appendingPathComponent($0) }
        .filter { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: $0.path, isDirectory: &d) && d.boolValue }
}
