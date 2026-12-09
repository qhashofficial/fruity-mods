// Tests of Launch: the open tool's arguments, a running modded FL, crash records, a start under way, the pid checks.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct LauncherTests {
    let home = tempDir()
    var paths: Paths { testPaths(home) }
    var info: PlatformInfo { try! JSONDecoder().decode(PlatformInfo.self, from: Data(platformJSON().utf8)) }
    var fl: FLApp { FLApp(url: fakeFL(in: home))! }

    final class Calls { var open: [[String]] = []; var activated: [Int32] = []; var posted: [(Int32, String)] = [] }

    func launcher(_ calls: Calls, platform: PlatformInfo?? = nil, live: [Int32: String] = [:]) -> Launcher {
        Launcher(paths: paths, platform: platform ?? info, open: { calls.open.append($0) }, pidPath: { live[$0] },
                 activate: { calls.activated.append($0) }, post: { calls.posted.append(($0, $1)) })
    }

    func runFile(pid: Int32, phase: String = "running") {
        write(#"{"pid": \#(pid), "started": "2026-12-08T06:00:00Z", "fl_app": "\#(fl.url.path)", "fl_build": "26.2.0.5708", "phase": "\#(phase)", "mods": [{"id": "ara", "name": "ARA", "version": "0.1.0", "state": "loaded", "reason": null}]}"#,
              paths.runDir.appendingPathComponent("\(pid).json"))
    }

    @Test func argumentsAsSpecified() throws {
        let calls = Calls()
        #expect(try launcher(calls).launch(fl: fl, project: nil) == .started)
        let support = paths.support.path
        #expect(calls.open == [["-n", "-a", fl.url.path, "--env", "DYLD_INSERT_LIBRARIES=\(support)/platform/fruitymods.dylib",
                                "--env", "FLMODS_SUPPORT_DIR=\(support)", "--args", "-ApplePersistenceIgnoreState", "YES"]])
        let project = "/Users/x/My Music/Ünï \"q\".flp"
        try FileManager.default.removeItem(at: paths.state.appendingPathComponent("launching"))
        #expect(try launcher(calls).launch(fl: fl, project: project) == .started)
        #expect(calls.open[1] == ["-n", "-a", fl.url.path, "--env", "DYLD_INSERT_LIBRARIES=\(support)/platform/fruitymods.dylib",
                                  "--env", "FLMODS_SUPPORT_DIR=\(support)", "--env", "FLMODS_OPEN_PROJECT=\(project)", project,
                                  "--args", "-ApplePersistenceIgnoreState", "YES"])
    }

    @Test func plainFLRunningStillStarts() throws {
        let calls = Calls()
        // a live FL Studio with no run file: plain FL
        #expect(try launcher(calls, live: [77: fl.url.path + "/Contents/MacOS/OsxFL"]).launch(fl: fl, project: nil) == .started)
        #expect(calls.open.count == 1)
    }

    @Test func moddedFLRunningIsActivated() throws {
        runFile(pid: 4242)
        let calls = Calls(), live: [Int32: String] = [4242: fl.url.path + "/Contents/MacOS/OsxFL"]
        #expect(try launcher(calls, live: live).launch(fl: fl, project: nil) == .activated(4242))
        #expect(calls.open.isEmpty && calls.activated == [4242])
        #expect(try launcher(calls, live: live).launch(fl: fl, project: "/p/a b.flp") == .openRequested(4242))
        #expect(calls.posted.count == 1 && calls.posted[0].0 == 4242 && calls.posted[0].1 == "/p/a b.flp")
        #expect(calls.open.isEmpty)
    }

    @Test func staleRunFileIsACrashRecord() throws {
        runFile(pid: 4243, phase: "loading:ara")
        let calls = Calls()
        #expect(try launcher(calls, live: [4243: "/bin/zsh"]).launch(fl: fl, project: nil) == .started)
        let record = try #require(RunState.all(paths).first)
        #expect(record.crashText.text == "FL Studio quit while loading ARA")
        #expect(record.crashText.culprit == "ara")
        #expect(record.mods.first?.reason == "")
    }

    @Test func errorsStartNothing() {
        let calls = Calls()
        #expect(throws: LaunchError.flMissing) { try launcher(calls).launch(fl: nil, project: nil) }
        let other = FLApp(url: fakeFL(in: home, name: "FL Studio 2027.app", build: "27.0.0.1"))!
        #expect(throws: LaunchError.unsupportedBuild("27.0.0.1")) { try launcher(calls).launch(fl: other, project: nil) }
        #expect(throws: LaunchError.platformMissing) { try launcher(calls, platform: .some(nil)).launch(fl: fl, project: nil) }
        #expect(calls.open.isEmpty)
        #expect(LaunchError.unsupportedBuild("27.0.0.1").localizedDescription == "FL Studio 27.0.0.1 isn't supported by this Fruity Mods")
    }

    /// A second Launch while the first FL hasn't written its run file starts nothing.
    @Test func secondLaunchWhileStarting() throws {
        let calls = Calls()
        #expect(try launcher(calls).launch(fl: fl, project: nil) == .started)
        #expect(try launcher(calls).launch(fl: fl, project: nil) == .starting)
        #expect(try launcher(calls).launch(fl: fl, project: "/p/a.flp") == .starting)
        #expect(calls.open.count == 1)
        let marker = paths.state.appendingPathComponent("launching")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: marker.path)
        #expect(try launcher(calls).launch(fl: fl, project: nil) == .started && calls.open.count == 2)
    }

    /// Launch waits while FL Mods waits to be moved over.
    @Test func blockedWhileFLModsWaits() throws {
        let calls = Calls()
        try FileManager.default.createDirectory(at: paths.oldSupport, withIntermediateDirectories: true)
        #expect(throws: LaunchError.migrationPending) { try launcher(calls).launch(fl: fl, project: nil) }
        #expect(calls.open.isEmpty)
        try Library(paths: paths, bundle: home).setRecord("migrated_from", .string("FL Mods"))
        #expect(try launcher(calls).launch(fl: fl, project: nil) == .started)
    }

    /// A pid another process got after the modded FL ended isn't that FL.
    @Test func reusedPidIsNotAlive() throws {
        runFile(pid: 4244)
        let record = try #require(RunState.all(paths).first)
        let path: (Int32) -> String? = { _ in self.fl.url.path + "/Contents/MacOS/OsxFL" }
        let written = ISO8601DateFormatter().date(from: "2026-12-08T06:00:00Z")!
        #expect(record.alive(pidPath: path, pidStart: { _ in written.addingTimeInterval(-0.4) }))
        #expect(record.alive(pidPath: path, pidStart: { _ in written.addingTimeInterval(0.9) }))   // the same second
        #expect(!record.alive(pidPath: path, pidStart: { _ in written.addingTimeInterval(5) }))
        #expect(record.alive(pidPath: path, pidStart: { _ in nil }))
        #expect(RunState.pidStart(getpid()).map { $0 < Date() } == true && RunState.pidStart(999_999) == nil)
    }

    /// Crash records past the newest three, and run files that don't read, go.
    @Test func pruneKeepsTheNewestRecords() throws {
        for (i, day) in ["01", "05", "03", "02", "04"].enumerated() {
            write(#"{"pid": \#(100 + i), "started": "2026-12-\#(day)T06:00:00Z", "fl_app": "/x", "phase": "running"}"#,
                  paths.runDir.appendingPathComponent("\(100 + i).json"))
        }
        write("{half", paths.runDir.appendingPathComponent("7.json"))
        write(#"{"pid": 9, "started": "2026-11-01T06:00:00Z", "fl_app": "/x", "phase": "running"}"#, paths.runDir.appendingPathComponent("9.json"))
        RunState.prune(paths) { $0.pid == 9 }
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.runDir.path).sorted() == ["101.json", "102.json", "104.json", "9.json"])
    }

    @Test func ownPidPath() {
        #expect(RunState.pidPath(getpid())?.isEmpty == false)
        #expect(RunState.pidPath(999_999) == nil)
    }
}
