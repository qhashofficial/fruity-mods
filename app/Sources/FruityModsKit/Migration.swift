// The one-time move from an FL Mods install to Fruity Mods.
import Foundation

/// Why the move from FL Mods can't happen now, in the user's words.
public enum MigrationError: Error, LocalizedError, Equatable {
    case flRunning, modsMissing([String])
    public var errorDescription: String? {
        switch self {
        case .flRunning: return "Quit FL Studio first: the old FL Mods install can only put FL's MIDI settings back while FL is closed"
        case .modsMissing(let ids): return "this Fruity Mods doesn't hold \(ids.joined(separator: " and ")), which replace FL Mods: install the full release"
        }
    }
}

/// Moves an `FL Mods` install over to Fruity Mods, once. Done means `installed.json` records `migrated_from`; until
/// then Launch waits (Launcher.blocker).
public enum Migration {
    /// `FL Mods` exists and no move has been recorded.
    public static func needed(home: URL, paths: Paths) -> Bool {
        FileManager.default.fileExists(atPath: paths.oldSupport.path)
            && (try? JSONValue.read(paths.installedFile))?["migrated_from"] == nil
    }

    /// Does the migration and returns its steps in words; `[]` when there was nothing to do. Nothing changes while FL
    /// runs or when the bundle lacks a mod that replaces the old one. The move is recorded last, so a run that stopped
    /// half-way is done again by the next one.
    public static func run(home: URL, paths: Paths, library: Library, flRunning: () -> Bool,
                           runScript: (URL, [String]) throws -> Void) throws -> [String] {
        guard needed(home: home, paths: paths) else { return [] }
        if flRunning() { throw MigrationError.flRunning }
        let fm = FileManager.default, old = paths.oldSupport, mods = Self.mods(paths)
        let missing = mods.filter { !fm.fileExists(atPath: library.bundle.appendingPathComponent("mods/\($0)/mod.json").path) }
        if !missing.isEmpty { throw MigrationError.modsMissing(missing) }
        var steps: [String] = []

        let ara = old.appendingPathComponent("ara"), araData = paths.data.appendingPathComponent("ara")
        if fm.fileExists(atPath: ara.path) && !fm.fileExists(atPath: araData.path) {
            try fm.createDirectory(at: paths.data, withIntermediateDirectories: true)
            try fm.copyItem(at: ara, to: araData)
            steps.append("ARA's data copied to \(araData.path)")
        }
        let oldMods = old.appendingPathComponent("old-mods"), legacy = paths.backups.appendingPathComponent("legacy")
        if fm.fileExists(atPath: oldMods.path) {
            try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: oldMods.path) {
                try? fm.removeItem(at: legacy.appendingPathComponent(name))
                try fm.moveItem(at: oldMods.appendingPathComponent(name), to: legacy.appendingPathComponent(name))
            }
            steps.append("old mods kept in \(legacy.path)")
        }
        let uninstaller = old.appendingPathComponent("uninstall.sh")
        if fm.fileExists(atPath: uninstaller.path) {
            try runScript(uninstaller, [])
            steps.append("the old launcher, FL script folder and F10 binding removed by FL Mods' own uninstaller")
        }
        for id in mods {
            try library.install(id)
            steps.append("\(id) installed")
        }
        if let settings = (try? JSONValue.read(old.appendingPathComponent("settings.json")))?.object {
            let store = SettingsStore(file: paths.settingsFile)
            for (key, value) in mergedSettings(old: settings, new: store.all(), defaults: library.settingDefaults()) {
                try store.set(key, value)
            }
            steps.append("settings kept")
        }
        if fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }   // the old uninstaller may have removed it
        try library.updateInstalled { $0["migrated_from"] = .string("FL Mods") }
        steps.append("FL Mods removed")
        return steps
    }

    /// The mods the move installs: Sync, and ARA when FL Mods had it. They replace what that install had, so the move
    /// installs them whatever their channel.
    public static func mods(_ paths: Paths) -> [String] {
        ["sync"] + (FileManager.default.fileExists(atPath: paths.oldSupport.appendingPathComponent("mods/ara").path) ? ["ara"] : [])
    }

    /// The old settings to write over the new file, as `key` or `name/entry`: every key (or entry of an object) the new
    /// file lacks or still holds at its default. A value set in Fruity Mods already is kept.
    static func mergedSettings(old: [String: JSONValue], new: [String: JSONValue], defaults: [String: JSONValue]) -> [(String, JSONValue)] {
        func untouched(_ key: String, _ value: JSONValue?) -> Bool { value == nil || value == defaults[key] }
        var out: [(String, JSONValue)] = []
        for (key, value) in old.sorted(by: { $0.key < $1.key }) {
            if let entries = value.object, let current = new[key]?.object {
                for (entry, v) in entries.sorted(by: { $0.key < $1.key }) where untouched("\(key)/\(entry)", current[entry]) && current[entry] != v {
                    out.append(("\(key)/\(entry)", v))
                }
            } else if untouched(key, new[key]) && new[key] != value {
                out.append((key, value))
            }
        }
        return out
    }

    /// Runs the old install's `uninstall.sh` with bash, pointed at the old folders whatever this process's environment
    /// says.
    public static func shellRunner(home: URL) -> (URL, [String]) throws -> Void {
        return { script, args in
            var env = ProcessInfo.processInfo.environment
            env["HOME"] = home.path
            env["FLMODS_SUPPORT_DIR"] = home.appendingPathComponent("Library/Application Support/FL Mods").path
            env["FLMODS_LOG_DIR"] = home.appendingPathComponent("Library/Logs/FL Mods").path
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [script.path] + args
            p.environment = env
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "\(script.path) failed with status \(p.terminationStatus)"])
            }
        }
    }
}
