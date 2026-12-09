// Starting FL Studio with mods as a second instance, or bringing the running one forward.
import Foundation

/// What Launch did: started FL, brought the running modded FL forward or asked it to open a project (its pid), or
/// nothing because a start is under way.
public enum LaunchOutcome: Equatable { case started, activated(Int32), openRequested(Int32), starting }

/// Why Launch can't start FL, in the user's words.
public enum LaunchError: Error, Equatable, LocalizedError {
    case flMissing, unsupportedBuild(String), platformMissing, migrationPending
    public var errorDescription: String? {
        switch self {
        case .flMissing: return "FL Studio wasn't found: choose it in Settings"
        case .unsupportedBuild(let build): return "FL Studio \(build) isn't supported by this Fruity Mods"
        case .platformMissing: return "the Fruity Mods platform isn't installed"
        case .migrationPending: return "FL Mods is still installed: move it over to Fruity Mods first"
        }
    }
}

/// Starts FL Studio with mods as a second instance beside plain FL, on the user's own FL profile, or brings the
/// running modded FL forward. FL on disk is never changed.
public struct Launcher {
    /// The distributed notification that asks a running modded FL to open a project. Its object is FL's pid, its
    /// userInfo["path"] the project.
    public static let openProjectNotification = "org.fruitymods.open-project"
    let paths: Paths, platform: PlatformInfo?
    let open: ([String]) throws -> Void, pidPath: (Int32) -> String?, pidStart: (Int32) -> Date?
    let activate: (Int32) -> Void, post: (Int32, String) -> Void

    /// `open` runs the open tool with its arguments, `pidPath` and `pidStart` look a process up, `activate` brings one
    /// forward, `post` sends it the open-project notification.
    public init(paths: Paths, platform: PlatformInfo?, open: @escaping ([String]) throws -> Void, pidPath: @escaping (Int32) -> String?,
                pidStart: @escaping (Int32) -> Date? = { _ in nil }, activate: @escaping (Int32) -> Void, post: @escaping (Int32, String) -> Void) {
        self.paths = paths; self.platform = platform; self.open = open; self.pidPath = pidPath; self.pidStart = pidStart
        self.activate = activate; self.post = post
    }

    /// The live modded FL, from its run-state file; a file whose process is gone doesn't count.
    public func running() -> RunState? { RunState.all(paths).first { $0.alive(pidPath: pidPath, pidStart: pidStart) } }

    /// Why Launch can't start FL now; nil when it can.
    public func blocker(fl: FLApp?) -> LaunchError? {
        guard let fl else { return .flMissing }
        // Both installs side by side would load both (FL Mods' F10 binding is still there).
        if Migration.needed(home: paths.home, paths: paths) { return .migrationPending }
        guard let platform else { return .platformMissing }
        return fl.supported(by: platform) ? nil : .unsupportedBuild(fl.build)
    }

    /// `/usr/bin/open`'s arguments. A project is a path string, kept byte for byte (a `URL` would decompose accented
    /// letters, and the platform names a project's backups by the bytes of its path).
    public func arguments(fl: FLApp, project: String?) -> [String] {
        var args = ["-n", "-a", fl.url.path, "--env", "DYLD_INSERT_LIBRARIES=\(paths.platformDylib.path)",
                    "--env", "FLMODS_SUPPORT_DIR=\(paths.support.path)"]
        if let project { args += ["--env", "FLMODS_OPEN_PROJECT=\(project)", project] }
        return args + ["--args", "-ApplePersistenceIgnoreState", "YES"]
    }

    /// How long a start counts as under way before FL has written its run file.
    public static let startWindow: TimeInterval = 30
    var startMarker: URL { paths.state.appendingPathComponent("launching") }

    /// A start asked for within `startWindow` whose FL hasn't written its run file yet: a second Launch waits for it.
    public func starting(now: Date = Date()) -> Bool {
        guard let at = (try? FileManager.default.attributesOfItem(atPath: startMarker.path))?[.modificationDate] as? Date else { return false }
        return now.timeIntervalSince(at) < Self.startWindow
    }

    /// Brings the running modded FL forward (asking it to open `project`), else starts FL with mods unless a start is
    /// under way. Throws the blocker when FL can't start.
    @discardableResult
    public func launch(fl: FLApp?, project: String?) throws -> LaunchOutcome {
        if let live = running() {
            activate(live.pid)
            guard let project else { return .activated(live.pid) }
            post(live.pid, project)
            return .openRequested(live.pid)
        }
        if starting() { return .starting }
        if let blocker = blocker(fl: fl) { throw blocker }
        try open(arguments(fl: fl!, project: project))
        try? FileManager.default.createDirectory(at: paths.state, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: startMarker.path, contents: nil)
        return .started
    }
}
