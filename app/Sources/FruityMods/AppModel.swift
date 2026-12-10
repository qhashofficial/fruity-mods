// The window's model: what it shows, read from disk, and every action, through FruityModsKit.
import AppKit
import Combine
import FruityModsKit
import SwiftUI

/// Everything the window shows, read from disk; reloaded when the app becomes active and every 2 s for the run state
/// (a modded FL starting or quitting). All changes go through the Kit.
@MainActor
final class AppModel: ObservableObject {
    /// The sidebar's screens; FRUITYMODS_SCREEN names the first one.
    enum Screen: String, CaseIterable, Identifiable {
        case launch, library, projects, settings, about
        var id: Self { self }  // the sidebar's List selects by id: it must be the Screen itself
        var title: String {
            switch self {
            case .launch: return "Launch"
            case .library: return "Library"
            case .projects: return "Projects"
            case .settings: return "Settings"
            case .about: return "About"
            }
        }
        var icon: String {
            switch self {
            case .launch: return "play.circle"
            case .library: return "puzzlepiece.extension"
            case .projects: return "clock.arrow.circlepath"
            case .settings: return "slider.horizontal.3"
            case .about: return "info.circle"
            }
        }
    }

    /// A short message at the bottom of the window.
    struct Notice: Equatable { let text: String; let error: Bool }

    let paths: Paths = System.paths
    let library: Library
    let store: SettingsStore

    @Published var screen: Screen
    @Published var platform: PlatformInfo?
    @Published var mods: [ModStatus] = []
    @Published var bundled: [Manifest] = []
    @Published var flApps: [FLApp] = []
    /// The FL Studio that Launch starts.
    @Published var fl: FLApp?
    /// The modded FL running now.
    @Published var running: RunState?
    /// Run files of modded FLs that ended without removing them.
    @Published var crashes: [RunState] = []
    /// Recent projects, those opened with mods first.
    @Published var recent: [RecentEntry] = []
    /// settings.json as last read.
    @Published var settings: [String: JSONValue] = [:]
    /// The last catalog fetched.
    @Published var catalog: Catalog?
    /// What the catalog has newer: "app" and mod ids.
    @Published var updates: [String] = []
    /// An update check or an update is under way.
    @Published var checking = false
    @Published var notice: Notice?
    /// An `FL Mods` install waits to be moved over: Launch is blocked, the banner offers the move.
    @Published var migrationPending = false

    private var timer: AnyCancellable?, active: AnyCancellable?

    init() {
        library = System.library(paths)
        store = SettingsStore(file: paths.settingsFile)
        screen = Screen(rawValue: System.env["FRUITYMODS_SCREEN"] ?? "") ?? .launch
        // An app replaced by hand brings its platform and first-party mods along.
        if let refreshed = try? library.refreshFromBundle(), !refreshed.isEmpty {
            System.log(paths, "refreshed from the app: \(refreshed.joined(separator: ", "))")
        }
        catalog = try? Catalog.read(paths.catalogCache)
        reload()
        timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.reloadRun() }
        active = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.reload() }
        if settings["app.auto_check"]?.bool ?? true { checkForUpdates(quiet: true) }
    }

    /// For an `FL Mods` install that setup didn't move: asks the user, then moves it over as setup would. A notice
    /// says how it went.
    func migrate() {
        let alert = NSAlert()
        alert.messageText = "Move FL Mods over to Fruity Mods?"
        alert.informativeText = "Your settings and ARA's data are kept and Sync (and ARA, if you had it) are installed from this app. "
            + "FL Mods' own uninstaller then removes its launcher, its FL script folder and its F10 binding. FL Studio must be closed."
        alert.addButton(withTitle: "Move Over")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        defer { reload() }
        do {
            let steps = try Migration.run(home: paths.home, paths: paths, library: library, flRunning: System.flRunning,
                                          runScript: Migration.shellRunner(home: paths.home))
            System.log(paths, "FL Mods moved over: " + steps.joined(separator: "; "))
            say("Your FL Mods install was moved over, settings included")
        } catch {
            say("FL Mods wasn't moved over yet: \(error.localizedDescription)", error: true)
        }
    }

    /// Reads everything again.
    func reload() {
        migrationPending = Migration.needed(home: paths.home, paths: paths)
        platform = library.platformInfo
        settings = store.all()
        bundled = library.bundled()
        flApps = System.findFL(paths)
        fl = FLApp.choose(preferred: settings["app.fl_app"]?.string, found: flApps, platform: platform)
        recent = Projects.merged(mru: Projects.flMRU(regXML: paths.flReg, flMajor: fl?.major ?? 26), journal: Projects.journal(paths))
        RunState.prune(paths) { $0.alive(pidPath: RunState.pidPath) }
        reloadRun()
    }

    /// Reads the run state again: the running FL, crash records, each mod's state.
    func reloadRun() {
        let launcher = System.launcher(paths, platform: platform)
        let all = RunState.all(paths)
        let live = launcher.running()
        if live != running { running = live }
        let dead = all.filter { !$0.alive(pidPath: RunState.pidPath) }
        if dead != crashes { crashes = dead }
        let status = ModStatus.of(library.installed(flBuild: fl?.build), running: live)
        if status != mods { mods = status }
    }

    // MARK: launching

    /// Why Launch can't start FL now; nil while a modded FL runs (Launch then brings it forward).
    var launchBlocker: LaunchError? { running == nil ? System.launcher(paths, platform: platform).blocker(fl: fl) : nil }

    /// Launches FL with mods (opening `project`) or brings the running one forward, and says what happened.
    func launch(project: String? = nil) {
        do {
            switch try System.launcher(paths, platform: platform).launch(fl: fl, project: project) {
            case .started: say("FL Studio is starting with mods")
            case .activated: say("FL Studio with mods brought forward")
            case .openRequested: say("Asked FL Studio to open \((project! as NSString).lastPathComponent)")
            case .starting: say("FL Studio with mods is still starting")
            }
            System.log(paths, "launch \(project ?? "")")
        } catch { fail(error) }
        reloadRun()
    }

    // MARK: library

    func setEnabled(_ id: String, _ on: Bool) { act { try self.library.setEnabled(id, on) } }
    func install(_ id: String) { act("\(name(id)) installed") { try self.library.install(id) } }
    func remove(_ id: String) { act("\(name(id)) removed") { try self.library.remove(id) } }

    /// A mod's name for messages, else its id.
    func name(_ id: String) -> String {
        mods.first { $0.id == id }?.manifest.name ?? bundled.first { $0.id == id }?.name ?? id
    }

    /// Bundled mods not installed yet; nightly ones only while Nightly mods is on.
    var available: [Manifest] { Nightly.offered(bundled, installed: Set(mods.map(\.id)), on: Nightly.on(settings)) }
    /// Available leaves out a nightly mod because Nightly mods is off.
    var nightlyHidden: Bool { Nightly.offered(bundled, installed: Set(mods.map(\.id)), on: true).count > available.count }

    // MARK: settings

    /// A settings row's value, else its default.
    func value(_ row: SettingRow) -> JSONValue? { SettingsStore.resolve(settings, row) }

    /// Writes a setting; choosing another FL Studio reloads everything.
    func set(_ key: String, _ value: JSONValue) {
        do { try store.set(key, value); settings = store.all() } catch { fail(error) }
        if key == "app.fl_app" { reload() }
    }

    /// Lets the user pick the FL Studio app to start.
    func chooseFL() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.message = "Choose the FL Studio app Fruity Mods starts"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard FLApp(url: url) != nil else { return say("\(url.lastPathComponent) isn't FL Studio", error: true) }
        set("app.fl_app", .string(url.path))
    }

    // MARK: crash records

    /// Removes a crash record.
    func dismiss(_ record: RunState) {
        if let file = record.file { try? FileManager.default.removeItem(at: file) }
        reloadRun()
    }

    /// Turns off the mod a crash record names and removes the record.
    func turnOff(_ id: String, dismissing record: RunState) {
        setEnabled(id, false)
        dismiss(record)
    }

    // MARK: updates

    /// Fetches the update channel's catalog off the main thread and lists what is newer. quiet: no notice (the check
    /// when the app starts).
    func checkForUpdates(quiet: Bool = false) {
        checking = true
        let channelLocal = settings["app.channel"]?.string == "local", folder = settings["app.local_catalog"]?.string
        let paths = self.paths, appSHA = library.installedRecord()["app"]?["sha256"]?.string
        let installed = (library.installedRecord()["mods"]?.object ?? [:]).compactMapValues { $0["sha256"]?.string }
        Task.detached {
            let result: Result<Catalog, Error> = Result {
                let fetcher: Fetcher = channelLocal && folder != nil ? LocalFetcher(folder: URL(fileURLWithPath: folder!))
                    : GitHubFetcher(repo: System.repo, http: GitHubFetcher.download, gh: { args in
                        let r = System.run("/usr/bin/env", ["gh"] + args)
                        if r.status != 0 { throw CLIError(r.error.isEmpty ? "gh failed" : r.error) }
                    })
                let work = FileManager.default.temporaryDirectory.appendingPathComponent("fruitymods-check-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: work) }
                let catalog = try Catalog.read(fetcher.fetch("catalog.json", to: work))
                try CLI.writeCatalogCache(catalog, paths)
                return catalog
            }
            await MainActor.run {
                self.checking = false
                switch result {
                case .success(let c):
                    self.catalog = c
                    self.updates = Updates.available(catalog: c, installedAppSHA: appSHA, installed: installed)
                    if !quiet { self.say(self.updates.isEmpty ? "Everything is up to date" : "An update is ready") }
                case .failure(let e):
                    if !quiet { self.fail(e) }
                }
            }
        }
    }

    /// Runs this app's own `update` (the same code as the command line), then offers to reopen.
    func update() {
        guard let app = System.appBundle else { return say("Updating works from Fruity Mods.app", error: true) }
        checking = true
        Task.detached {
            let r = System.run(app.appendingPathComponent("Contents/MacOS/FruityMods").path, ["update"])
            await MainActor.run {
                self.checking = false
                if r.status == 0 {
                    self.updates = []
                    self.say("Updated. Reopen Fruity Mods to use the new version")
                } else {
                    self.say(r.error.isEmpty ? "The update failed" : r.error, error: true)
                }
                self.reload()
            }
        }
    }

    /// Uninstalls (settings, mod data and project backups stay), then quits.
    func uninstall() {
        do {
            try Uninstall.run(paths, purge: false)
            NSApp.terminate(nil)
        } catch { fail(error) }
    }

    // MARK: notices

    /// Shows a notice for 4 seconds.
    func say(_ text: String, error: Bool = false) {
        withAnimation(.easeOut(duration: 0.2)) { notice = Notice(text: text, error: error) }
        let shown = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.notice == shown { withAnimation(.easeIn(duration: 0.2)) { self?.notice = nil } }
        }
    }

    /// Shows an error as a notice, capitalized.
    func fail(_ error: Error) { say(error.localizedDescription.prefix(1).uppercased() + error.localizedDescription.dropFirst(), error: true) }

    private func act(_ success: String? = nil, _ body: () throws -> Void) {
        do { try body(); if let success { say(success) } } catch { fail(error) }
        reload()
    }

    // MARK: about

    /// The last `lines` lines of a log, read from its last 256 KB.
    func logTail(_ file: URL, lines: Int = 200) -> [String] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return Array(String(decoding: data.suffix(256 * 1024), as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init).filter { !$0.isEmpty }.suffix(lines))
    }

    /// What Copy diagnostics puts on the pasteboard: versions, FL, macOS, the running FL and every mod's state.
    var diagnostics: String {
        var flLine = "FL Studio: not found"
        if let fl {
            let support = platform.map { fl.supported(by: $0) ? "supported" : "not supported" } ?? "?"
            flLine = "FL Studio: \(fl.build) at \(fl.url.path), \(support)"
        }
        var lines: [String] = ["Fruity Mods \(System.appVersion) (\(System.appCommit))"]
        lines.append("platform: " + (platform.map { "\($0.version) (\($0.commit)), API \($0.abi)" } ?? "not installed"))
        lines.append(flLine)
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("running with mods: " + (running.map { "pid \($0.pid), \($0.phase)" } ?? "no"))
        lines += mods.map { "\($0.id) \($0.manifest.version) \($0.state.rawValue)" + ($0.reason.isEmpty ? "" : ": \($0.reason)") }
        if let r = running { lines += [r.hooks, r.anchors].compactMap { $0 }.filter { !$0.isEmpty } }
        return lines.joined(separator: "\n")
    }
}
