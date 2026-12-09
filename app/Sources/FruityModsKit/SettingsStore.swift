// settings.json, which the app and the platform inside FL share.
import Foundation

/// `settings.json`, which the platform inside FL writes too: every change is read-merge-write under `flock` on
/// `settings.json.lock` and written atomically, so neither program loses the other's keys. Unknown keys are kept.
public final class SettingsStore {
    public let file: URL
    var lockFile: URL { file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent + ".lock") }

    public init(file: URL) { self.file = file }

    /// Every stored value. A file that isn't a JSON object is renamed `settings.json.bad` and reads as empty.
    public func all() -> [String: JSONValue] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }   // reading creates nothing
        return (try? locked { try readFile() }) ?? [:]
    }

    /// The stored value when it has the row's type, else the row's default. A key without a row: the stored value.
    public func value(_ key: String, rows: [SettingRow]) -> JSONValue? {
        let stored = lookup(all(), key)
        guard let row = rows.first(where: { $0.key == key }) else { return stored }
        if let stored, Self.fits(stored, row) { return stored }
        return row.default
    }

    /// Sets one key; `name/entry` sets one entry of the object `name` (`shortcuts/create_bus`).
    public func set(_ key: String, _ value: JSONValue) throws {
        try locked {
            var all = try readFile()
            if lookup(all, key) == value && FileManager.default.fileExists(atPath: file.path) { return }   // no write, no wake-up in FL
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                var inner = all[parts[0]]?.object ?? [:]
                inner[parts[1]] = value
                all[parts[0]] = .object(inner)
            } else {
                all[key] = value
            }
            try writeJSON(.object(all), to: file)
        }
    }

    /// Sets a top-level key from its value in the file as it is now, under the lock: FL's change made a moment ago is
    /// the one changed (a list both edit, `mods.disabled`).
    public func update(_ key: String, _ change: (JSONValue?) -> JSONValue) throws {
        try locked {
            var all = try readFile()
            all[key] = change(all[key])
            try writeJSON(.object(all), to: file)
        }
    }

    /// Removes one key (or one entry of `name/entry`).
    public func remove(_ key: String) throws {
        try locked {
            var all = try readFile()
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            if parts.count == 2, var inner = all[parts[0]]?.object {
                inner[parts[1]] = nil
                all[parts[0]] = .object(inner)
            } else {
                all[key] = nil
            }
            try writeJSON(.object(all), to: file)
        }
    }

    /// A row's value in an already read dictionary: the stored one when it fits the row, else the row's default.
    public static func resolve(_ all: [String: JSONValue], _ row: SettingRow) -> JSONValue? {
        guard let key = row.key else { return nil }
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        let stored = parts.count == 2 ? all[parts[0]]?[parts[1]] : all[key]
        if let stored, fits(stored, row) { return stored }
        return row.default
    }

    /// Whether a stored value is usable for its row: a bool for `bool`, a string for the text kinds, one of the
    /// options for `choice`.
    static func fits(_ value: JSONValue, _ row: SettingRow) -> Bool {
        switch row.type {
        case "bool": return value.bool != nil
        case "text", "shortcut": return value.string != nil
        case "color": return value.string?.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
        case "choice":
            guard value.string != nil || value.number != nil else { return false }
            return row.options?.contains { $0.first == value.text } ?? true
        default: return true
        }
    }

    func lookup(_ all: [String: JSONValue], _ key: String) -> JSONValue? {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        return parts.count == 2 ? all[parts[0]]?[parts[1]] : all[key]
    }

    private func readFile() throws -> [String: JSONValue] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        if let object = (try? JSONValue.parse(data))?.object { return object }
        let bad = file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent + ".bad")
        try? FileManager.default.removeItem(at: bad)
        try FileManager.default.moveItem(at: file, to: bad)
        return [:]
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(lockFile.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: lockFile.path]) }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}
