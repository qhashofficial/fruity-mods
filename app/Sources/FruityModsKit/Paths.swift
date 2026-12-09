// Where Fruity Mods keeps its files, and the guard that keeps any build but the installed app out of the account's
// real folders.
import Foundation

/// A build that isn't the installed app was pointed at the account's real folders (Paths.current).
public enum PathsError: Error, LocalizedError, Equatable {
    case realFolders(String)
    public var errorDescription: String? {
        guard case .realFolders(let executable) = self else { return nil }
        return "\(executable) isn't the installed Fruity Mods.app (in Applications): it leaves your Fruity Mods and FL Mods "
            + "folders alone. Set HOME or FLMODS_SUPPORT_DIR to a test folder, or FLMODS_REAL_FOLDERS=1 to use the real ones"
    }
}

/// Where Fruity Mods keeps its files. Every folder can be moved by an environment variable, so tests and the demo run
/// in a temporary home without touching the real one.
public struct Paths: Equatable {
    /// The home, the support and log folders and the support folder's parts: `projectBackups` holds the platform's
    /// copies of opened projects, `backups` earlier copies of the platform and the mods, `runDir` the run-state files.
    public let home, support, logs, platform, mods, data, state, runDir, projectBackups, backups: URL
    /// `catalogCache`: the last catalog fetched. `uninstallScript`: the standalone uninstall.sh that setup copies here.
    public let settingsFile, installedFile, recentFile, catalogCache, uninstallScript: URL
    /// FL Studio's own settings file (read only: the recent projects list).
    public let flReg: URL
    /// The support folder of the old `FL Mods` install, which Migration moves over.
    public let oldSupport: URL
    /// Where Fruity Mods.app is installed, and removed from by Uninstall.
    public let applicationsDirs: [URL]
    /// Where FL Studio is looked for besides Spotlight.
    public let flSearchDirs: [URL]

    /// The paths under `home`. FLMODS_SUPPORT_DIR, FLMODS_LOG_DIR, FLMODS_FL_REG, FLMODS_APPS_DIR and
    /// FLMODS_SEARCH_DIRS (colon-separated) in `env` move theirs.
    public init(home: URL, env: [String: String]) {
        func dir(_ key: String, _ fallback: URL) -> URL {
            if let value = env[key], !value.isEmpty { return URL(fileURLWithPath: value, isDirectory: true) }
            return fallback
        }
        self.home = home
        let library = home.appendingPathComponent("Library")
        support = dir("FLMODS_SUPPORT_DIR", library.appendingPathComponent("Application Support/Fruity Mods"))
        logs = dir("FLMODS_LOG_DIR", library.appendingPathComponent("Logs/Fruity Mods"))
        platform = support.appendingPathComponent("platform")
        mods = support.appendingPathComponent("mods")
        data = support.appendingPathComponent("data")
        state = support.appendingPathComponent("state")
        runDir = state.appendingPathComponent("run")
        projectBackups = support.appendingPathComponent("Project Backups")
        backups = support.appendingPathComponent("backups")
        settingsFile = support.appendingPathComponent("settings.json")
        installedFile = state.appendingPathComponent("installed.json")
        recentFile = state.appendingPathComponent("recent.json")
        catalogCache = state.appendingPathComponent("catalog.json")
        uninstallScript = support.appendingPathComponent("uninstall.sh")
        if let reg = env["FLMODS_FL_REG"], !reg.isEmpty {
            flReg = URL(fileURLWithPath: reg)
        } else {
            flReg = library.appendingPathComponent("Preferences/Image-Line/reg.xml")
        }
        oldSupport = library.appendingPathComponent("Application Support/FL Mods")
        if let apps = env["FLMODS_APPS_DIR"], !apps.isEmpty {
            applicationsDirs = [URL(fileURLWithPath: apps, isDirectory: true)]
        } else {
            applicationsDirs = [URL(fileURLWithPath: "/Applications", isDirectory: true), home.appendingPathComponent("Applications")]
        }
        if let dirs = env["FLMODS_SEARCH_DIRS"], !dirs.isEmpty {
            flSearchDirs = dirs.split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
        } else {
            flSearchDirs = [URL(fileURLWithPath: "/Applications", isDirectory: true), home.appendingPathComponent("Applications")]
        }
    }

    /// The paths of this process: `$HOME` (so a temporary home moves everything), then the account's home. The
    /// account's real folders (its home, its Fruity Mods support or log folder) only for the installed app, `Fruity
    /// Mods.app` in /Applications or ~/Applications, or with `FLMODS_REAL_FOLDERS=1` (the installer): any other build,
    /// `swift run` included, stops here before it changes anything, as the platform does outside FL.
    public static func current(_ env: [String: String] = ProcessInfo.processInfo.environment,
                               executable: String? = Bundle.main.executablePath, accountHome: URL = accountHome) throws -> Paths {
        let home = env["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? accountHome.path
        let paths = Paths(home: URL(fileURLWithPath: home, isDirectory: true), env: env)
        guard paths.reachesReal(accountHome: accountHome), env["FLMODS_REAL_FOLDERS"] != "1" else { return paths }
        let installed = ["/Applications", accountHome.appendingPathComponent("Applications").path].map {
            canonical(URL(fileURLWithPath: $0).appendingPathComponent("Fruity Mods.app/Contents/MacOS/FruityMods"))
        }
        if let executable, installed.contains(canonical(URL(fileURLWithPath: executable))) { return paths }
        throw PathsError.realFolders(executable ?? "?")
    }

    /// The account's home from the user database, whatever `HOME` or `CFFIXED_USER_HOME` say.
    public static var accountHome: URL {
        URL(fileURLWithPath: getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory(), isDirectory: true)
    }

    /// Whether these paths reach the account's own files: its home (the old `FL Mods` folder, its Applications) or its
    /// support or log folder.
    public func reachesReal(accountHome: URL) -> Bool {
        let real = Paths(home: accountHome, env: [:])
        return [(home, accountHome), (support, real.support), (logs, real.logs)].contains { Self.canonical($0) == Self.canonical($1) }
    }

    static func canonical(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    public var platformDylib: URL { platform.appendingPathComponent("fruitymods.dylib") }
    public var platformManifest: URL { platform.appendingPathComponent("platform.json") }
    /// The platform's log, which FL with mods writes.
    public var logFile: URL { logs.appendingPathComponent("fruitymods.log") }
    /// The app's own log.
    public var managerLog: URL { logs.appendingPathComponent("manager.log") }
}
