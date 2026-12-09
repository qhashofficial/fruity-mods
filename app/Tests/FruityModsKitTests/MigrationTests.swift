// Tests of the move from an FL Mods install.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct MigrationTests {
    let home = tempDir()
    var old: URL { home.appendingPathComponent("Library/Application Support/FL Mods") }
    let settings = #"{"ableton_mode": true, "nobody.knows": {"a": [1, "b"]}, "shortcuts": {"create_bus": "ctrl+b"}}"#

    func makeOld() {
        write(settings, old.appendingPathComponent("settings.json"))
        write("plist", old.appendingPathComponent("ara/modules.plist"))
        write("x", old.appendingPathComponent("old-mods/x"))
        write(#"{"id": "ara"}"#, old.appendingPathComponent("mods/ara/mod.json"))
        write("#!/bin/bash\n", old.appendingPathComponent("uninstall.sh"))
    }

    @Test func movesEverything() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        var calls: [(URL, [String])] = []
        #expect(Migration.needed(home: home, paths: paths))
        let steps = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { calls.append(($0, $1)) })
        #expect(!steps.isEmpty)
        #expect(try JSONValue.read(paths.settingsFile) == JSONValue.parse(Data(settings.utf8)))
        #expect(read(paths.data.appendingPathComponent("ara/modules.plist")) == "plist")
        #expect(read(paths.backups.appendingPathComponent("legacy/x")) == "x")
        #expect(calls.count == 1 && calls[0].0.lastPathComponent == "uninstall.sh" && calls[0].1.isEmpty)
        #expect(exists(paths.mods.appendingPathComponent("sync/mod.json")))
        #expect(exists(paths.mods.appendingPathComponent("ara/mod.json")))
        #expect(!exists(old))
        #expect(lib.installedRecord()["migrated_from"] == .string("FL Mods"))
        #expect(try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in }) == [])
    }

    @Test func noARAWithoutIt() throws {
        makeOld()
        try FileManager.default.removeItem(at: old.appendingPathComponent("mods/ara"))
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        _ = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in })
        #expect(exists(paths.mods.appendingPathComponent("sync")))
        #expect(!exists(paths.mods.appendingPathComponent("ara")))
    }

    @Test func flRunningChangesNothing() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        #expect(throws: MigrationError.flRunning) {
            try Migration.run(home: home, paths: paths, library: lib, flRunning: { true }, runScript: { _, _ in Issue.record("ran the script") })
        }
        #expect(read(old.appendingPathComponent("settings.json")) == settings)
        #expect(exists(old.appendingPathComponent("old-mods/x")))
        #expect(!exists(paths.support))
    }

    @Test func failedScriptIsRetried() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        struct Boom: Error {}
        #expect(throws: Boom.self) { try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in throw Boom() }) }
        #expect(Migration.needed(home: home, paths: paths))
        _ = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in })
        #expect(!exists(old))
    }

    /// A settings.json the platform or the app wrote first doesn't count as moved over; its untouched keys take the
    /// old values, the ones set in Fruity Mods stay.
    @Test func settingsFileFirstStillMoves() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        write(modJSON("sync", extra: #", "settings": [{"key": "ableton_mode", "label": "Sync", "type": "bool", "default": false}, "#
                      + #"{"type": "shortcut", "command": "create_bus", "label": "Bus", "default": "ctrl+b"}]"#),
              lib.bundle.appendingPathComponent("mods/sync/mod.json"))
        #expect(lib.settingDefaults() == ["ableton_mode": .bool(false), "shortcuts/create_bus": .string("ctrl+b"), "platform.backup_on_open": .bool(true)])
        write(#"{"platform.backup_on_open": true, "ableton_mode": false, "shortcuts": {"create_bus": "ctrl+x", "other": "y"}}"#, paths.settingsFile)
        let defaults: [String: JSONValue] = ["ableton_mode": .bool(false), "shortcuts/create_bus": .string("ctrl+b")]
        #expect(Migration.needed(home: home, paths: paths))
        #expect(Migration.mergedSettings(old: try JSONValue.parse(Data(settings.utf8)).object!, new: SettingsStore(file: paths.settingsFile).all(),
                                         defaults: defaults).map(\.0) == ["ableton_mode", "nobody.knows"])
        _ = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in })
        let all = SettingsStore(file: paths.settingsFile).all()
        #expect(all["ableton_mode"] == .bool(true))   // at its default in the new file: the old value
        #expect(all["shortcuts"]?["create_bus"] == .string("ctrl+x"))   // changed in Fruity Mods: kept
        #expect(all["shortcuts"]?["other"] == .string("y") && all["nobody.knows"]?["a"] != nil && all["platform.backup_on_open"] == .bool(true))
        #expect(!exists(old) && !Migration.needed(home: home, paths: paths))
    }

    /// The record, not the settings file, says the move is done.
    @Test func recordedMoveIsNotRepeated() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        try lib.setRecord("migrated_from", .string("FL Mods"))
        #expect(!Migration.needed(home: home, paths: paths))
    }

    /// No move without the mods that replace FL Mods in the bundle (an app run without its bundle).
    @Test func noMoveWithoutTheMods() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home, mods: ["radial"]))
        #expect(throws: MigrationError.modsMissing(["sync", "ara"])) {
            try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in Issue.record("ran the script") })
        }
        #expect(exists(old.appendingPathComponent("old-mods/x")) && !exists(paths.support))
    }

    /// The old uninstaller may remove the old folder itself: the move still completes.
    @Test func oldFolderGoneAfterItsUninstaller() throws {
        makeOld()
        let paths = testPaths(home), lib = Library(paths: paths, bundle: fakeBundle(home))
        let old = self.old
        _ = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false },
                              runScript: { _, _ in try FileManager.default.removeItem(at: old.appendingPathComponent("uninstall.sh")) })
        let gone = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false }, runScript: { _, _ in })
        #expect(gone == [] && lib.installedRecord()["migrated_from"] == .string("FL Mods"))
        makeOld()
        try lib.setRecord("migrated_from", .null)
        try lib.updateInstalled { $0["migrated_from"] = nil }
        _ = try Migration.run(home: home, paths: paths, library: lib, flRunning: { false },
                              runScript: { _, _ in try FileManager.default.removeItem(at: old) })
        #expect(lib.installedRecord()["migrated_from"] == .string("FL Mods"))
    }

    @Test func realOldUninstallerRuns() throws {
        makeOld()
        write("#!/bin/bash\necho \"$FLMODS_SUPPORT_DIR\" > \"$HOME/ran\"\n", old.appendingPathComponent("uninstall.sh"))
        try Migration.shellRunner(home: home)(old.appendingPathComponent("uninstall.sh"), [])
        #expect(read(home.appendingPathComponent("ran")) == old.path + "\n")
    }
}
