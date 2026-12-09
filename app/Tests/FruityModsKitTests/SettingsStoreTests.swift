// Tests of settings.json: merges, the lock, wrong types, shortcut entries.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct SettingsStoreTests {
    let rows = [SettingRow(key: "t.flag", label: "Flag", type: "bool", default: .bool(true)),
                SettingRow(key: "t.mode", label: "Mode", type: "choice", default: .string("a"), options: [["a", "A"], ["b", "B"]]),
                SettingRow(key: "t.color", label: "Color", type: "color", default: .string("#FF8800"))]

    @Test func setKeepsUnknownKeys() throws {
        let file = tempDir().appendingPathComponent("settings.json")
        write(#"{"nobody.knows": [1, 2], "log_level": "debug"}"#, file)
        let store = SettingsStore(file: file)
        try store.set("t.flag", .bool(false))
        let all = store.all()
        #expect(all["nobody.knows"] == .array([.number(1), .number(2)]))
        #expect(all["log_level"] == .string("debug"))
        #expect(all["t.flag"] == .bool(false))
    }

    @Test func twoWritersLoseNothing() throws {
        let file = tempDir().appendingPathComponent("settings.json")
        let a = SettingsStore(file: file), b = SettingsStore(file: file)
        for i in 0..<20 { try (i % 2 == 0 ? a : b).set("k\(i)", .number(Double(i))) }
        let all = a.all()
        #expect(all.count == 20)
        #expect((0..<20).allSatisfy { all["k\($0)"] == .number(Double($0)) })
    }

    @Test func concurrentWritersLoseNothing() throws {
        let file = tempDir().appendingPathComponent("settings.json")
        DispatchQueue.concurrentPerform(iterations: 40) { i in try? SettingsStore(file: file).set("c\(i)", .bool(true)) }
        #expect(SettingsStore(file: file).all().count == 40)
    }

    /// Switching mods reads mods.disabled under the lock: switches made at the same time all stay.
    @Test func concurrentSwitchesLoseNone() throws {
        let home = tempDir()
        let lib = Library(paths: testPaths(home), bundle: home)
        DispatchQueue.concurrentPerform(iterations: 30) { i in try? lib.setEnabled("mod\(i)", false) }
        #expect(Set(lib.disabled) == Set((0..<30).map { "mod\($0)" }))
    }

    @Test func corruptFileBecomesBad() throws {
        let dir = tempDir()
        let file = dir.appendingPathComponent("settings.json")
        write("[not an object]", file)
        let store = SettingsStore(file: file)
        #expect(store.all().isEmpty)
        #expect(read(dir.appendingPathComponent("settings.json.bad")) == "[not an object]")
        try store.set("a", .string("b"))
        #expect(store.all() == ["a": .string("b")])
    }

    @Test func defaultsForMissingOrWrongType() throws {
        let file = tempDir().appendingPathComponent("settings.json")
        write(##"{"t.flag": "x", "t.mode": "z", "t.color": "#12345G", "free": 3}"##, file)
        let store = SettingsStore(file: file)
        #expect(store.value("t.flag", rows: rows) == .bool(true))
        #expect(store.value("t.mode", rows: rows) == .string("a"))
        #expect(store.value("t.color", rows: rows) == .string("#FF8800"))
        #expect(store.value("free", rows: rows) == .number(3))
        try store.set("t.mode", .string("b"))
        #expect(store.value("t.mode", rows: rows) == .string("b"))
    }

    @Test func readingCreatesNothing() {
        let dir = tempDir().appendingPathComponent("support")
        #expect(SettingsStore(file: dir.appendingPathComponent("settings.json")).all().isEmpty)
        #expect(!exists(dir))
    }

    @Test func shortcutEntryOnly() throws {
        let file = tempDir().appendingPathComponent("settings.json")
        write(#"{"shortcuts": {"remove_bus": "ctrl+r", "create_bus": "ctrl+b"}}"#, file)
        let store = SettingsStore(file: file)
        try store.set("shortcuts/create_bus", .string("ctrl+shift+b"))
        #expect(store.all()["shortcuts"] == .object(["remove_bus": .string("ctrl+r"), "create_bus": .string("ctrl+shift+b")]))
        #expect(store.value("shortcuts/create_bus", rows: []) == .string("ctrl+shift+b"))
    }
}
