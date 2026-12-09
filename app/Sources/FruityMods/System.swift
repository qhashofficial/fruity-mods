// The app's ties to the system: processes, the open tool, notifications, this app's bundle and the app's log.
import AppKit
import FruityModsKit

/// The Kit's closures for the real world: processes, the open tool, notifications, this app's bundle.
enum System {
    static let env = ProcessInfo.processInfo.environment
    /// The GitHub repository the Stable channel downloads from.
    static let repo = "qhashofficial/fruity-mods"
    /// This process's folders, set once by main.swift through `Paths.current()` (its real-folder guard).
    nonisolated(unsafe) static var paths: Paths!

    /// The app's Resources (`platform/`, `mods/`); `FLMODS_BUNDLE_DIR` replaces them for tests and the demo.
    static var bundleResources: URL {
        if let dir = env["FLMODS_BUNDLE_DIR"], !dir.isEmpty { return URL(fileURLWithPath: dir, isDirectory: true) }
        return Bundle.main.resourceURL ?? Bundle.main.bundleURL
    }

    /// This app when it runs from a bundle (not from `swift run`).
    static var appBundle: URL? { Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL : nil }

    /// The version and the commit bundle.sh stamped into Info.plist; "dev" and "" outside a bundle.
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
    static var appCommit: String { Bundle.main.infoDictionary?["FMCommit"] as? String ?? "" }

    /// The Library on this app's bundle.
    static func library(_ paths: Paths) -> Library { Library(paths: paths, bundle: bundleResources) }

    /// FL Studio apps on this Mac. Search folders given by `FLMODS_SEARCH_DIRS` replace the defaults, Spotlight
    /// included.
    static func findFL(_ paths: Paths) -> [FLApp] {
        FLApp.find(searchDirs: paths.flSearchDirs, spotlight: env["FLMODS_SEARCH_DIRS"] == nil ? FLApp.spotlight : { [] })
    }

    /// The FL Studio to start: the one chosen in Settings, else the best found (FLApp.choose).
    static func chosenFL(_ paths: Paths, found: [FLApp], platform: PlatformInfo?) -> FLApp? {
        FLApp.choose(preferred: SettingsStore(file: paths.settingsFile).all()["app.fl_app"]?.string, found: found, platform: platform)
    }

    /// Any FL Studio process (`pgrep -x OsxFL`, looked up in PATH so tests can stand in for it).
    static func flRunning() -> Bool { run("/usr/bin/env", ["pgrep", "-x", "OsxFL"]).status == 0 }

    /// A Launcher on the real system; FLMODS_OPEN_TOOL replaces /usr/bin/open.
    static func launcher(_ paths: Paths, platform: PlatformInfo?) -> Launcher {
        Launcher(paths: paths, platform: platform, open: { args in
            let tool = env["FLMODS_OPEN_TOOL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin/open"
            let r = spawn(tool, args)
            if r.status != 0 { throw CLIError(r.error.isEmpty ? "open failed with status \(r.status)" : r.error) }
        }, pidPath: RunState.pidPath, pidStart: RunState.pidStart, activate: { pid in
            NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        }, post: { pid, path in
            DistributedNotificationCenter.default().postNotificationName(
                .init(Launcher.openProjectNotification), object: String(pid), userInfo: ["path": path], deliverImmediately: true)
        })
    }

    /// Runs a tool and waits: its status, its output and its trimmed stderr; status 127 when it can't start.
    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> (status: Int32, output: String, error: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return (127, "", "\(tool): \(error.localizedDescription)") }
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self),
                String(decoding: e, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Runs a tool with its arguments byte for byte (Process passes them through the file system's representation,
    /// which decomposes accented letters: a project path must reach FL as FL recorded it). Its status and stderr.
    static func spawn(_ tool: String, _ args: [String]) -> (status: Int32, error: String) {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return (127, "no pipe") }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, fds[1], 2)
        posix_spawn_file_actions_addclose(&actions, fds[0])
        let argv: [UnsafeMutablePointer<CChar>?] = ([tool] + args).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, tool, &actions, nil, argv, environ)
        close(fds[1])
        let err = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true).readDataToEndOfFile()
        guard rc == 0 else { return (127, "\(tool): \(String(cString: strerror(rc)))") }
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        return (code, String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// One line in `manager.log`.
    static func log(_ paths: Paths, _ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        try? FileManager.default.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: paths.managerLog) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: paths.managerLog)
        }
    }
}

/// An error whose text is the whole message.
struct CLIError: Error, LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
