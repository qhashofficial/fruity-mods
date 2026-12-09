// The run-state files a modded FL writes: which FL runs with mods, what each mod did, and crash records.
import Darwin
import Foundation

/// One mod as the running FL reports it: `state` is loaded, failed or off, with the reason.
public struct ModState: Codable, Equatable {
    public var id, name, version, state, reason: String
    public init(id: String, name: String, version: String, state: String, reason: String) {
        self.id = id; self.name = name; self.version = version; self.state = state; self.reason = reason
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        reason = (try? c.decodeIfPresent(String.self, forKey: .reason)) ?? ""
    }
}

/// `state/run/<pid>.json`, written by the platform inside a modded FL and removed when FL quits. A file whose process
/// is gone is a crash record.
public struct RunState: Codable, Equatable {
    /// The platform inside that FL.
    public struct Platform: Codable, Equatable { public var version, commit: String? }
    public var pid: Int32
    /// `phase`: "starting", "loading:<id>" while a mod starts, then "running".
    public var started, flApp, flBuild, phase: String
    /// Why FL's hooks or anchors are off; nil or empty when they work.
    public var hooks, anchors: String?
    public var platform: Platform?
    public var mods: [ModState]
    /// The file it was read from.
    public var file: URL?

    enum CodingKeys: String, CodingKey { case pid, started, phase, hooks, anchors, platform, mods, flApp = "fl_app", flBuild = "fl_build" }

    public init(pid: Int32, started: String = "", flApp: String, flBuild: String = "", phase: String, mods: [ModState] = []) {
        self.pid = pid; self.started = started; self.flApp = flApp; self.flBuild = flBuild; self.phase = phase; self.mods = mods
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pid = try c.decode(Int32.self, forKey: .pid)
        started = try c.decodeIfPresent(String.self, forKey: .started) ?? ""
        flApp = try c.decodeIfPresent(String.self, forKey: .flApp) ?? ""
        flBuild = try c.decodeIfPresent(String.self, forKey: .flBuild) ?? ""
        phase = try c.decodeIfPresent(String.self, forKey: .phase) ?? ""
        hooks = try? c.decodeIfPresent(String.self, forKey: .hooks)
        anchors = try? c.decodeIfPresent(String.self, forKey: .anchors)
        platform = try? c.decodeIfPresent(Platform.self, forKey: .platform)
        mods = (try? c.decodeIfPresent([ModState].self, forKey: .mods)) ?? []
    }

    /// Every run file that reads, live or not, by file name.
    public static func all(_ paths: Paths) -> [RunState] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.runDir.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted().compactMap { name in
            let url = paths.runDir.appendingPathComponent(name)
            guard var s = try? JSONDecoder().decode(RunState.self, from: Data(contentsOf: url)) else { return nil }
            s.file = url
            return s
        }
    }

    /// The pid is the live FL Studio that wrote the file: its executable is `<fl_app>/Contents/MacOS/OsxFL` and it
    /// started no later than the file's `started` (a later process is another one that got the pid of an ended FL).
    public func alive(pidPath: (Int32) -> String?, pidStart: (Int32) -> Date? = RunState.pidStart) -> Bool {
        guard let path = pidPath(pid) else { return false }
        let expected = URL(fileURLWithPath: flApp).appendingPathComponent("Contents/MacOS/OsxFL")
        guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path else { return false }
        guard let start = pidStart(pid), let written = ISO8601DateFormatter().date(from: started) else { return true }
        return start.timeIntervalSince1970.rounded(.down) <= written.timeIntervalSince1970   // `started` has whole seconds
    }

    /// Removes the crash records past the newest `keep` (by `started`) and run files that don't read: one left by each
    /// FL that ended badly would otherwise stay for good.
    public static func prune(_ paths: Paths, keep: Int = 3, alive: (RunState) -> Bool) {
        let records = all(paths), readable = Set(records.compactMap { $0.file?.lastPathComponent })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.runDir.path)) ?? []
        for name in names where name.hasSuffix(".json") && !readable.contains(name) {
            try? FileManager.default.removeItem(at: paths.runDir.appendingPathComponent(name))
        }
        for old in records.filter({ !alive($0) }).sorted(by: { $0.started > $1.started }).dropFirst(keep) {
            if let file = old.file { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// What a crash record says, and the mod to offer turning off.
    public var crashText: (text: String, culprit: String?) {
        if phase.hasPrefix("loading:") {
            let id = String(phase.dropFirst("loading:".count))
            return ("FL Studio quit while loading \(mods.first { $0.id == id }?.name ?? id)", id)
        }
        if phase == "starting" { return ("FL Studio quit while Fruity Mods was starting", nil) }
        return ("FL Studio with mods quit unexpectedly", nil)
    }

    /// When a process started, nil when there is none.
    public static func pidStart(_ pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1e6)
    }

    /// The executable path of a process, nil when there is none.
    public static func pidPath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(cString: buffer) : nil
    }
}
