// Removing Fruity Mods.
import Foundation

/// Removes Fruity Mods: the app, `platform/`, `mods/`, `state/`, `backups/`. `settings.json`, `data/` and
/// `Project Backups/` stay unless `purge`, which removes the support and log folders whole. The standalone
/// `uninstall.sh` does the same when the app is gone.
public enum Uninstall {
    /// The app's bundle id: only an app with it is removed.
    public static let bundleID = "org.fruitymods.manager"

    /// Refused while FL Studio with mods runs (it has the platform's files open); `moddedFL` answers that, the
    /// run-state files by default.
    @discardableResult
    public static func run(_ paths: Paths, purge: Bool, moddedFL: ((Paths) -> Bool)? = nil) throws -> [URL] {
        let running = moddedFL ?? { p in RunState.all(p).contains { $0.alive(pidPath: RunState.pidPath) } }
        if running(paths) {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: "quit FL Studio with mods first"])
        }
        for dir in [paths.support, paths.logs] where dir.standardizedFileURL.lastPathComponent != "Fruity Mods" {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: "refusing to remove from \(dir.path): not a \"Fruity Mods\" folder"])
        }
        let fm = FileManager.default
        var removed: [URL] = []
        for dir in paths.applicationsDirs {
            let app = dir.appendingPathComponent("Fruity Mods.app")
            if NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String == bundleID {
                try fm.removeItem(at: app); removed.append(app)
            }
        }
        let parts = purge ? [paths.support, paths.logs]
            : [paths.platform, paths.mods, paths.state, paths.backups, paths.uninstallScript,
               paths.support.appendingPathComponent("settings.json.lock")]
        for url in parts where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url); removed.append(url) }
        return removed
    }
}
