// Tests of the library (install, remove, switch, the gate on disk, refresh), uninstalling, choosing FL, mod states.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct LibraryTests {
    let home = tempDir()
    var paths: Paths { testPaths(home) }
    var library: Library { Library(paths: paths, bundle: fakeBundle(home)) }

    @Test func installRecordsAndBacksUp() throws {
        let lib = library
        try lib.install("ara")
        #expect(exists(paths.mods.appendingPathComponent("ara/mod.json")))
        #expect(lib.installedRecord()["mods"]?["ara"]?["version"] == .string("0.1.0"))
        #expect(lib.installedRecord()["mods"]?["ara"]?["source"] == .string("bundled"))
        try lib.install("ara")
        #expect(lib.backups(of: "ara").count == 1)
        try lib.install("ara"); try lib.install("ara"); try lib.install("ara")
        #expect(lib.backups(of: "ara").count == 3)
        #expect(lib.backups(of: "ara").allSatisfy { exists($0.appendingPathComponent("mod.json")) })
    }

    @Test func removeAndSwitch() throws {
        let lib = library
        try lib.installPlatform()
        try lib.install("ara")
        try lib.install("sync")
        try lib.setEnabled("ara", false)
        #expect(SettingsStore(file: paths.settingsFile).all()["mods.disabled"] == .array([.string("ara")]))
        let mods = lib.installed(flBuild: "26.2.0.5708")
        #expect(mods.map(\.manifest.id) == ["ara", "sync"])
        #expect(mods[0].refusal == "turned off" && !mods[0].enabled)
        #expect(mods[1].refusal == nil && mods[1].enabled)
        try lib.setEnabled("ara", true)
        #expect(lib.installed(flBuild: nil)[0].refusal == nil)
        try lib.remove("ara")
        #expect(!exists(paths.mods.appendingPathComponent("ara")))
        #expect(lib.installedRecord()["mods"]?["ara"] == nil)
        #expect(throws: LibraryError.notInstalled("ara")) { try lib.remove("ara") }
    }

    @Test func gateOnDisk() throws {
        let lib = library
        try lib.installPlatform()
        write(modJSON("dep", extra: #", "depends": ["missing"]"#), paths.mods.appendingPathComponent("dep/mod.json"))
        write(modJSON("chain", extra: #", "depends": ["dep"]"#), paths.mods.appendingPathComponent("chain/mod.json"))
        write(modJSON("old", extra: #", "fl_builds": ["25.1.0.1000"]"#), paths.mods.appendingPathComponent("old/mod.json"))
        write("{broken", paths.mods.appendingPathComponent("broken/mod.json"))
        let r = Dictionary(uniqueKeysWithValues: lib.installed(flBuild: "26.2.0.5708").map { ($0.manifest.id, $0.refusal) })
        #expect(r["dep"] == "needs the mod missing, which isn't loaded")
        #expect(r["chain"] == "needs the mod dep, which isn't loaded")
        #expect(r["old"] == "made for FL 25.1.0.1000, this is FL 26.2.0.5708")
        #expect(r["broken"] == "no mod.json")
    }

    @Test func platformReplacedByRename() throws {
        let lib = library
        try lib.installPlatform()
        let handle = try FileHandle(forReadingFrom: paths.platformDylib)
        write(platformJSON(commit: "2b3c4d5"), lib.bundle.appendingPathComponent("platform/platform.json"))
        write("new platform dylib", lib.bundle.appendingPathComponent("platform/fruitymods.dylib"))
        try lib.installPlatform()
        #expect(String(decoding: handle.readDataToEndOfFile(), as: UTF8.self) == "platform dylib")
        #expect(read(paths.platformDylib) == "new platform dylib")
        #expect(lib.platformInfo?.commit == "2b3c4d5")
        #expect(lib.backups(of: "platform").count == 1)
    }

    /// An id is a folder name under mods/, never a path.
    @Test func idsThatArePathsAreRefused() throws {
        let lib = library
        try lib.install("ara")
        write("keep", paths.settingsFile)
        for id in ["", "..", "../..", "ara/..", "../platform", "A", "x", ".hidden", "a/b"] {
            #expect(throws: LibraryError.invalidID(id)) { try lib.remove(id) }
            #expect(throws: LibraryError.invalidID(id)) { try lib.install(id) }
            #expect(throws: LibraryError.invalidID(id)) { try lib.setEnabled(id, false) }
        }
        let folder = home.appendingPathComponent("elsewhere/evil")
        write(modJSON("../platform"), folder.appendingPathComponent("mod.json"))
        #expect(throws: LibraryError.invalidID("../platform")) { try lib.install("../platform", from: folder) }
        #expect(exists(paths.mods.appendingPathComponent("ara/mod.json")) && read(paths.settingsFile) == "keep")
    }

    @Test func wrongIdChangesNothing() throws {
        let lib = library
        let folder = home.appendingPathComponent("elsewhere/xx")
        write(modJSON("other"), folder.appendingPathComponent("mod.json"))
        #expect(throws: LibraryError.wrongID(expected: "xx", found: "other")) { try lib.install("xx", from: folder) }
        #expect(!exists(paths.mods.appendingPathComponent("xx")))
        #expect(!exists(paths.installedFile))
    }

    @Test func refreshFromBundle() throws {
        let lib = library
        #expect(try lib.refreshFromBundle() == ["platform"])   // a fresh home gets the platform
        try lib.install("ara")
        write(modJSON("mine"), paths.mods.appendingPathComponent("mine/mod.json"))
        #expect(try lib.refreshFromBundle() == [])
        write(platformJSON(commit: "9f9f9f9"), lib.bundle.appendingPathComponent("platform/platform.json"))
        write("ara dylib 2", lib.bundle.appendingPathComponent("mods/ara/ara.dylib"))
        #expect(try lib.refreshFromBundle() == ["platform", "ara"])
        #expect(read(paths.mods.appendingPathComponent("ara/ara.dylib")) == "ara dylib 2")
        #expect(lib.platformInfo?.commit == "9f9f9f9")
        #expect(exists(paths.mods.appendingPathComponent("mine/mod.json")))
        #expect(!exists(paths.mods.appendingPathComponent("sync")))
    }
}

/// Nightly mods (still in development): offered and installed only with Nightly mods on or --nightly; one installed
/// stays installed, loads and keeps its updates whatever the setting.
@Suite struct NightlyTests {
    let home = tempDir()
    var paths: Paths { testPaths(home) }
    /// The fake bundle with Sync marked nightly.
    var library: Library {
        let bundle = fakeBundle(home)
        write(modJSON("sync", extra: #", "channel": "nightly""#), bundle.appendingPathComponent("mods/sync/mod.json"))
        return Library(paths: paths, bundle: bundle)
    }

    @Test func availableListsNightlyOnlyWhenOn() {
        let bundled = library.bundled()
        #expect(bundled.map(\.nightly) == [false, false, true])   // ara, radial, sync
        #expect(Nightly.offered(bundled, installed: [], on: false).map(\.id) == ["ara", "radial"])
        #expect(Nightly.offered(bundled, installed: [], on: true).map(\.id) == ["ara", "radial", "sync"])
        #expect(Nightly.offered(bundled, installed: ["ara", "sync"], on: true).map(\.id) == ["radial"])
        #expect(!Nightly.on([:]) && !Nightly.on([Nightly.key: .string("yes")]) && Nightly.on([Nightly.key: .bool(true)]))
    }

    @Test func newInstallNeedsTheSettingOrTheFlag() throws {
        let lib = library
        #expect(throws: LibraryError.nightly("Sync")) { try lib.checkNightly("sync", nightly: false) }
        #expect(LibraryError.nightly("Sync").localizedDescription
                == "Sync is a nightly mod, still in development: add --nightly, or turn on Nightly mods in the app's Settings")
        try lib.checkNightly("ara", nightly: false)
        try lib.checkNightly("gone", nightly: false)   // not in the bundle: install says why
        #expect(throws: LibraryError.invalidID("../x")) { try lib.checkNightly("../x", nightly: true) }
        try lib.checkNightly("sync", nightly: true)
        let folder = home.appendingPathComponent("elsewhere/late")
        write(modJSON("late", extra: #", "channel": "nightly""#), folder.appendingPathComponent("mod.json"))
        #expect(throws: LibraryError.nightly("Late")) { try lib.checkNightly("late", from: folder, nightly: false) }
        try SettingsStore(file: paths.settingsFile).set(Nightly.key, .bool(true))
        try lib.checkNightly("sync", nightly: false)
        try lib.checkNightly("late", from: folder, nightly: false)
    }

    @Test func installedStaysWhateverTheSetting() throws {
        let lib = library
        try lib.installPlatform()
        try lib.install("sync")
        try SettingsStore(file: paths.settingsFile).set(Nightly.key, .bool(false))
        try lib.checkNightly("sync", nightly: false)
        let sync = lib.installed(flBuild: "26.2.0.5708").first { $0.manifest.id == "sync" }
        #expect(sync?.manifest.nightly == true && sync?.enabled == true && sync?.refusal == nil)
        write("sync dylib 2", lib.bundle.appendingPathComponent("mods/sync/sync.dylib"))
        #expect(try lib.refreshFromBundle() == ["sync"])
        #expect(read(paths.mods.appendingPathComponent("sync/sync.dylib")) == "sync dylib 2")
    }
}

@Suite struct UninstallTests {
    @Test func keepsSettingsUnlessPurged() throws {
        let home = tempDir()
        let paths = Paths(home: home, env: ["FLMODS_APPS_DIR": home.appendingPathComponent("Apps").path])
        let lib = Library(paths: paths, bundle: fakeBundle(home))
        _ = try lib.refreshFromBundle()
        try lib.install("ara")
        try lib.install("ara")
        try SettingsStore(file: paths.settingsFile).set("x", .bool(true))
        write("d", paths.data.appendingPathComponent("ara/modules.plist"))
        write("b", paths.projectBackups.appendingPathComponent("Song 12345678/2026-12-08 06.00.00.flp"))
        write("log", paths.logFile)
        let app = home.appendingPathComponent("Apps/Fruity Mods.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        (["CFBundleIdentifier": Uninstall.bundleID] as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        try Uninstall.run(paths, purge: false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.support.path).sorted() == ["Project Backups", "data", "settings.json"])
        #expect(!exists(app))
        #expect(exists(paths.logFile))
        try Uninstall.run(paths, purge: true)
        #expect(!exists(paths.support) && !exists(paths.logs))
    }

    /// Uninstall refuses while FL Studio with mods runs.
    @Test func notWhileModdedFLRuns() throws {
        let home = tempDir()
        let paths = Paths(home: home, env: ["FLMODS_APPS_DIR": home.appendingPathComponent("Apps").path])
        _ = try Library(paths: paths, bundle: fakeBundle(home)).refreshFromBundle()
        #expect(throws: (any Error).self) { try Uninstall.run(paths, purge: true, moddedFL: { _ in true }) }
        #expect(exists(paths.platform))
        try Uninstall.run(paths, purge: false, moddedFL: { _ in false })
        #expect(!exists(paths.platform))
    }

    /// Like uninstall.sh, it removes only from folders named "Fruity Mods".
    @Test func onlyFromFruityModsFolders() throws {
        let home = tempDir()
        write("keep", home.appendingPathComponent("elsewhere/settings.json"))
        for env in [["FLMODS_SUPPORT_DIR": home.appendingPathComponent("elsewhere").path],
                    ["FLMODS_SUPPORT_DIR": home.appendingPathComponent("elsewhere/Fruity Mods/..").path],
                    ["FLMODS_LOG_DIR": home.path]] {
            let paths = Paths(home: home, env: env.merging(["FLMODS_APPS_DIR": home.appendingPathComponent("Apps").path]) { $1 })
            #expect(throws: (any Error).self) { try Uninstall.run(paths, purge: true) }
        }
        #expect(read(home.appendingPathComponent("elsewhere/settings.json")) == "keep")
    }

    @Test func choosesFL() {
        let dir = tempDir()
        let info = try! JSONDecoder().decode(PlatformInfo.self, from: Data(platformJSON().utf8))
        let bad = FLApp(url: fakeFL(in: dir, name: "FL Studio A.app", build: "25.0.0.1"))!
        let good = FLApp(url: fakeFL(in: dir, name: "FL Studio B.app"))!
        #expect(FLApp.choose(preferred: nil, found: [bad, good], platform: info) == good)
        #expect(FLApp.choose(preferred: bad.url.path, found: [bad, good], platform: info) == bad)
        #expect(FLApp.choose(preferred: "/gone/FL.app", found: [bad, good], platform: info) == good)
        #expect(FLApp.choose(preferred: nil, found: [bad], platform: nil) == bad)
        #expect(FLApp.choose(preferred: nil, found: [], platform: info) == nil)
    }
}

@Suite struct ModStatusTests {
    func mod(_ id: String, _ enabled: Bool = true, _ refusal: String? = nil) -> InstalledMod {
        InstalledMod(manifest: Manifest(id: id, name: id, version: "0.1.0"), enabled: enabled, refusal: refusal)
    }

    @Test func onDisk() {
        let s = ModStatus.of([mod("a"), mod("b", false, "turned off"), mod("c", true, "made for FL 25, this is FL 26")], running: nil)
        #expect(s.map(\.state) == [.on, .off, .refused])
        #expect(s[2].reason == "made for FL 25, this is FL 26")
    }

    @Test func whileFLRuns() {
        let run = RunState(pid: 1, flApp: "/x", phase: "running", mods: [
            ModState(id: "a", name: "a", version: "", state: "loaded", reason: ""),
            ModState(id: "b", name: "b", version: "", state: "loaded", reason: ""),
            ModState(id: "c", name: "c", version: "", state: "failed", reason: "its start returned 3"),
            ModState(id: "d", name: "d", version: "", state: "off", reason: "turned off")])
        let s = ModStatus.of([mod("a"), mod("b", false, "turned off"), mod("c"), mod("d"), mod("e")], running: run)
        #expect(s.map(\.state) == [.on, .needsRestart, .failed, .needsRestart, .needsRestart])
        #expect(s[2].reason == "its start returned 3")
    }
}
