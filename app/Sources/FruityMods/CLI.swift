// The command line: `FruityMods <command>`.
import Foundation
import FruityModsKit

/// `FruityMods <command>`: the same install logic as the window, for the installer, the tests and scripts. Exit 0, or
/// 1 with one line on stderr.
enum CLI {
    /// First arguments that run the command line instead of the window (main.swift).
    static let commands = ["setup", "list", "install", "remove", "enable", "disable", "launch", "update", "uninstall", "help", "--help"]

    static let usage = """
    usage: FruityMods <command>
      setup [--fl <app>] [--with a,b] [--nightly] [--catalog <folder>] [--app-sha256 <sha>]
                                                             install the platform, move FL Mods over, install mods
      list [--json]                                          the platform, FL Studio and the mods
      install <id> [--from <folder>] [--nightly]             install a mod from this app or a folder
      remove <id> | enable <id> | disable <id>
      launch [project]                                       start FL Studio with mods (or bring it forward)
      update [--from <folder>]                               update the app, the platform and the mods
      uninstall [--purge]                                    remove Fruity Mods; --purge also its settings and logs
    """

    /// Runs one command and returns its exit status.
    static func run(_ args: [String]) -> Int32 {
        let paths: Paths = System.paths
        do {
            var rest = Array(args.dropFirst())
            switch args[0] {
            case "setup": try setup(paths, &rest)
            case "list": try list(paths, json: rest.contains("--json"))
            case "install":
                let from = option("--from", &rest).map { URL(fileURLWithPath: $0) }
                let id = try argument(rest, "install <id>")
                let lib = System.library(paths)
                try lib.checkNightly(id, from: from, nightly: rest.contains("--nightly"))
                try lib.install(id, from: from)
                print("\(id) installed")
            case "remove": try System.library(paths).remove(try argument(rest, "remove <id>")); print("removed")
            case "enable", "disable":
                let id = try argument(rest, "\(args[0]) <id>")
                let lib = System.library(paths)
                guard lib.installed(flBuild: nil).contains(where: { $0.manifest.id == id }) else { throw LibraryError.notInstalled(id) }
                try lib.setEnabled(id, args[0] == "enable")
                print("\(id) turned \(args[0] == "enable" ? "on" : "off"); FL Studio applies it at its next start")
            case "launch": try launch(paths, project: rest.first.map { $0.hasPrefix("/") ? $0 : FileManager.default.currentDirectoryPath + "/" + $0 })
            case "update": try update(paths, from: option("--from", &rest))
            case "uninstall":
                for url in try Uninstall.run(paths, purge: rest.contains("--purge")) { print("removed \(url.path)") }
            default: print(usage)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("FruityMods \(args[0]): \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    static func option(_ name: String, _ args: inout [String]) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        args.removeSubrange(i...(i + 1))
        return value
    }

    static func argument(_ args: [String], _ form: String) throws -> String {
        guard let a = args.first(where: { !$0.hasPrefix("--") }) else { throw CLIError("usage: FruityMods \(form)") }
        return a
    }

    /// The installer's step: moves FL Mods over, installs or refreshes the platform and the mods from the bundle (and
    /// those --with names), records FL, the update channel and the app's release, copies the standalone uninstaller.
    /// A nightly mod in --with stops it before anything changes, unless --nightly, which also turns Nightly mods on.
    /// One `step` line for FL Studio, then for each thing it changed, in that order, as get.sh prints its own.
    static func setup(_ paths: Paths, _ args: inout [String]) throws {
        let flArg = option("--fl", &args), with = option("--with", &args), catalog = option("--catalog", &args)
        let appSHA = option("--app-sha256", &args), nightly = args.contains("--nightly")
        let lib = System.library(paths)
        let wanted = (with ?? "").split(separator: ",").map(String.init)
        let moving = Migration.needed(home: paths.home, paths: paths) ? Migration.mods(paths) : []
        for id in wanted where !moving.contains(id) { try lib.checkNightly(id, nightly: nightly) }
        var fl: FLApp?
        if let flArg {
            let url = URL(fileURLWithPath: flArg).standardizedFileURL
            guard let app = FLApp(url: url.resolvingSymlinksInPath()) else { throw CLIError("not an FL Studio app: \(url.path)") }
            fl = app
        } else {
            fl = System.chosenFL(paths, found: System.findFL(paths), platform: lib.bundledPlatformInfo)
        }
        if let fl {
            let reason = (lib.bundledPlatformInfo ?? lib.platformInfo).flatMap { fl.unsupportedReason($0) }
            step(reason.map { "\(fl.name) found: \($0)" } ?? "\(fl.name) \(fl.build) found, supported", ok: reason == nil)
        } else {
            step("FL Studio not found: choose it in the app's Settings", ok: false)
        }
        for done in try Migration.run(home: paths.home, paths: paths, library: lib, flRunning: System.flRunning,
                                      runScript: Migration.shellRunner(home: paths.home)) {
            step("FL Mods: \(done)")
        }
        let names = Dictionary(lib.bundled().map { ($0.id, $0.name) }) { first, _ in first }
        let hadPlatform = lib.platformInfo != nil, refreshed = try lib.refreshFromBundle()
        if refreshed.contains("platform") {
            step(hadPlatform ? "Platform updated" : "Platform installed")
        } else if hadPlatform {
            step("Platform up to date")
        }
        for id in refreshed where id != "platform" { step("\(names[id] ?? id) updated") }
        let installed = Set(lib.installed(flBuild: nil).map(\.manifest.id))
        for id in wanted where !installed.contains(id) {
            try lib.install(id)
            step("\(names[id] ?? id) installed")
        }
        let settings = SettingsStore(file: paths.settingsFile)
        if flArg != nil, let fl { try settings.set("app.fl_app", .string(fl.url.path)) }   // a found FL stays a guess
        if nightly { try settings.set(Nightly.key, .bool(true)) }
        if let catalog {
            let folder = URL(fileURLWithPath: catalog).standardizedFileURL
            try settings.set("app.channel", .string("local"))
            try settings.set("app.local_catalog", .string(folder.path))
            if let c = try? Catalog.read(folder.appendingPathComponent("catalog.json")) {
                try lib.updateApp(record: c.app)
            }
        }
        if let appSHA, catalog == nil {  // get.sh's zip: the release this app came in, so an update check knows it
            try lib.recordApp(version: System.appVersion, commit: System.appCommit, sha256: appSHA)
        }
        let script = System.bundleResources.appendingPathComponent("uninstall.sh")
        if FileManager.default.fileExists(atPath: script.path) {
            try? FileManager.default.removeItem(at: paths.uninstallScript)
            try FileManager.default.copyItem(at: script, to: paths.uninstallScript)
        }
    }

    /// One installer step's line, the way get.sh prints its own: "  ✓ text", or "  ! text" for one that needs a look;
    /// the mark in color only when stdout is a terminal.
    static func step(_ text: String, ok: Bool = true) {
        let mark = ok ? "✓" : "!"
        print(isatty(STDOUT_FILENO) != 0 ? "  \u{1B}[\(ok ? 32 : 33)m\(mark)\u{1B}[0m \(text)" : "  \(mark) \(text)")
    }

    static func list(_ paths: Paths, json: Bool) throws {
        let lib = System.library(paths)
        let platform = lib.platformInfo
        let fl = System.chosenFL(paths, found: System.findFL(paths), platform: platform)
        let running = System.launcher(paths, platform: platform).running()
        let mods = ModStatus.of(lib.installed(flBuild: fl?.build), running: running)
        if json {
            let out: JSONValue = .object([
                "platform": platform.map { .object(["version": .string($0.version), "commit": .string($0.commit)]) } ?? .null,
                "fl": fl.map { f in .object(["path": .string(f.url.path), "build": .string(f.build),
                                             "supported": .bool(platform.map { f.supported(by: $0) } ?? false)]) } ?? .null,
                "running": running.map { .number(Double($0.pid)) } ?? .null,
                "mods": .array(mods.map { m in .object([
                    "id": .string(m.id), "name": .string(m.manifest.name), "version": .string(m.manifest.version),
                    "commit": .string(m.manifest.commit ?? ""), "channel": .string(m.manifest.channel ?? ""), "enabled": .bool(m.enabled),
                    "state": .string(m.state.rawValue), "reason": .string(m.reason)]) }),
            ])
            print(String(decoding: try out.data(), as: UTF8.self))
            return
        }
        print("platform: " + (platform.map { "\($0.version) (\($0.commit))" } ?? "not installed"))
        if let fl {
            let support = platform.map { fl.supported(by: $0) ? ", supported" : ", not supported" } ?? ""
            print("FL Studio: \(fl.build) at \(fl.url.path)\(support)")
        } else {
            print("FL Studio: not found")
        }
        if let running { print("running with mods: pid \(running.pid)") }
        for m in mods {
            print("\(m.id)  \(m.manifest.version)\(m.manifest.nightly ? " (nightly)" : "")  \(m.state.rawValue)" + (m.reason.isEmpty ? "" : ": \(m.reason)"))
        }
    }

    static func launch(_ paths: Paths, project: String?) throws {
        let lib = System.library(paths)
        let fl = System.chosenFL(paths, found: System.findFL(paths), platform: lib.platformInfo)
        switch try System.launcher(paths, platform: lib.platformInfo).launch(fl: fl, project: project) {
        case .started: print("FL Studio started with mods")
        case .activated(let pid): print("FL Studio with mods is running (pid \(pid)): brought forward")
        case .openRequested(let pid): print("FL Studio with mods (pid \(pid)) asked to open the project")
        case .starting: print("FL Studio with mods is still starting: nothing else started")
        }
    }

    /// The catalog of the channel (or `--from`), then the app when its zip differs: fetched, verified, swapped in, and
    /// the new app's `setup` run so the platform and mods follow it.
    static func update(_ paths: Paths, from: String?) throws {
        let settings = SettingsStore(file: paths.settingsFile).all()
        let fetcher: Fetcher
        if let folder = from ?? (settings["app.channel"]?.string == "local" ? settings["app.local_catalog"]?.string : nil) {
            fetcher = LocalFetcher(folder: URL(fileURLWithPath: folder))
        } else {
            fetcher = GitHubFetcher(repo: System.repo, http: GitHubFetcher.download, gh: { args in
                let r = System.run("/usr/bin/env", ["gh"] + args)
                if r.status != 0 { throw CLIError(r.error.isEmpty ? "gh failed" : r.error) }
            })
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("fruitymods-update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let catalog = try Catalog.read(fetcher.fetch("catalog.json", to: work))
        try writeCatalogCache(catalog, paths)
        let lib = System.library(paths)
        let installedMods = (lib.installedRecord()["mods"]?.object ?? [:]).compactMapValues { $0["sha256"]?.string }
        let todo = Updates.available(catalog: catalog, installedAppSHA: lib.installedRecord()["app"]?["sha256"]?.string, installed: installedMods)
        if todo.isEmpty { print("everything is up to date"); return }
        for id in todo where id != "app" {
            guard let entry = catalog.mods.first(where: { $0.id == id }), let url = entry.url, let sha = entry.sha256 else { continue }
            let zip = try Updates.fetchVerified(fetcher, name: url, sha256: sha, to: work)
            let unpacked = work.appendingPathComponent("mod-\(id)")
            try unzip(zip, to: unpacked)
            try lib.install(id, from: findFolder(unpacked) { FileManager.default.fileExists(atPath: $0.appendingPathComponent("mod.json").path) })
            print("\(id) updated")
        }
        guard todo.contains("app") else { return }
        guard let app = System.appBundle else { throw CLIError("run update from Fruity Mods.app to replace the app") }
        let zip = try Updates.fetchVerified(fetcher, name: catalog.app.url, sha256: catalog.app.sha256, to: work)
        let unpacked = work.appendingPathComponent("app")
        try unzip(zip, to: unpacked)
        let newApp = try findFolder(unpacked) { $0.pathExtension == "app" }
        try Updates.replaceApp(with: newApp, at: app)
        try lib.updateApp(record: catalog.app)
        print("Fruity Mods \(catalog.app.version) (\(catalog.app.commit)) installed")
        let r = System.run(app.appendingPathComponent("Contents/MacOS/FruityMods").path, ["setup"])
        if !r.output.isEmpty { print(r.output, terminator: "") }
        if r.status != 0 { throw CLIError(r.error.isEmpty ? "the new app's setup failed" : r.error) }
    }

    /// Keeps the catalog in state/catalog.json for the window's Updates list.
    static func writeCatalogCache(_ catalog: Catalog, _ paths: Paths) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: paths.state, withIntermediateDirectories: true)
        try encoder.encode(catalog).write(to: paths.catalogCache, options: .atomic)
    }

    static func unzip(_ zip: URL, to folder: URL) throws {
        let r = System.run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        if r.status != 0 { throw CLIError("couldn't unpack \(zip.lastPathComponent): \(r.error)") }
    }

    /// The first folder (breadth first, the folder itself included) that matches.
    static func findFolder(_ root: URL, _ match: (URL) -> Bool) throws -> URL {
        var queue = [root]
        while !queue.isEmpty {
            let dir = queue.removeFirst()
            if match(dir) { return dir }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for n in names.sorted() where !n.hasPrefix(".") && n != "__MACOSX" {
                var isDir: ObjCBool = false
                let url = dir.appendingPathComponent(n)
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { queue.append(url) }
            }
        }
        throw CLIError("nothing usable in \(root.lastPathComponent)")
    }
}

extension Library {
    /// Records the app's release in `installed.json` (`app`: version, commit, sha256 of its zip).
    func updateApp(record app: Catalog.AppEntry) throws { try recordApp(version: app.version, commit: app.commit, sha256: app.sha256) }

    /// The same from its parts (setup with get.sh's --app-sha256).
    func recordApp(version: String, commit: String, sha256: String) throws {
        try setRecord("app", .object(["version": .string(version), "commit": .string(commit), "sha256": .string(sha256),
                                      "installed_at": .string(ISO8601DateFormatter().string(from: Date()))]))
    }
}
