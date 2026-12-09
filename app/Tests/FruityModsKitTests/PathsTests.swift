// Tests of the paths, their environment variables and the real-folder guard.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct PathsTests {
    @Test func defaults() {
        let p = Paths(home: URL(fileURLWithPath: "/Users/x"), env: [:])
        #expect(p.support.path.hasSuffix("Library/Application Support/Fruity Mods"))
        #expect(p.logs.path.hasSuffix("Library/Logs/Fruity Mods"))
        #expect(p.platform.path == "/Users/x/Library/Application Support/Fruity Mods/platform")
        #expect(p.runDir.path == "/Users/x/Library/Application Support/Fruity Mods/state/run")
        #expect(p.settingsFile.lastPathComponent == "settings.json")
        #expect(p.projectBackups.lastPathComponent == "Project Backups")
        #expect(p.applicationsDirs.map(\.path) == ["/Applications", "/Users/x/Applications"])
        #expect(p.flReg.path == "/Users/x/Library/Preferences/Image-Line/reg.xml")
        #expect(p.oldSupport.path == "/Users/x/Library/Application Support/FL Mods")
    }

    @Test func environmentWins() {
        let p = Paths(home: URL(fileURLWithPath: "/Users/x"),
                      env: ["FLMODS_SUPPORT_DIR": "/tmp/s", "FLMODS_LOG_DIR": "/tmp/l", "FLMODS_APPS_DIR": "/tmp/a", "FLMODS_FL_REG": "/tmp/reg.xml"])
        #expect(p.support.path == "/tmp/s")
        #expect(p.logs.path == "/tmp/l")
        #expect(p.mods.path == "/tmp/s/mods")
        #expect(p.applicationsDirs.map(\.path) == ["/tmp/a"])
        #expect(p.flReg.path == "/tmp/reg.xml")
    }

    @Test func homeFromEnvironment() throws {
        #expect(try Paths.current(["HOME": "/tmp/h"]).support.path == "/tmp/h/Library/Application Support/Fruity Mods")
    }

    /// The account's real folders only for the installed app or with the explicit switch.
    @Test func realFoldersOnlyForTheInstalledApp() throws {
        let account = tempDir("account")
        func paths(_ env: [String: String], _ executable: String) throws -> Paths {
            try Paths.current(env, executable: executable, accountHome: account)
        }
        let real = ["HOME": account.path], devBuild = "/tmp/fl-mods/app/.build/debug/FruityMods"
        #expect(throws: PathsError.self) { try paths(real, devBuild) }
        #expect(throws: PathsError.self) { try paths([:], devBuild) }   // no HOME: the account's
        #expect(throws: PathsError.self) { try paths(real, "/tmp/build/Fruity Mods.app/Contents/MacOS/FruityMods") }
        #expect(throws: PathsError.self) { try paths(real, "/Applications/Fruity Mods 2.app/Contents/MacOS/FruityMods") }
        #expect(throws: PathsError.self) {   // a test home, but the real support folder named
            try paths(["HOME": "/tmp/h", "FLMODS_SUPPORT_DIR": account.path + "/Library/Application Support/Fruity Mods"], devBuild)
        }
        #expect(try paths(real, "/Applications/Fruity Mods.app/Contents/MacOS/FruityMods").support.path.hasPrefix(account.path))
        #expect(try paths(real, account.path + "/Applications/Fruity Mods.app/Contents/MacOS/FruityMods").home.path == account.path)
        #expect(try paths(real.merging(["FLMODS_REAL_FOLDERS": "1"]) { $1 }, devBuild).home.path == account.path)
        #expect(try paths(["HOME": "/tmp/h"], devBuild).home.path == "/tmp/h")
        #expect(try paths(["HOME": "/tmp/h", "FLMODS_SUPPORT_DIR": "/tmp/s"], devBuild).support.path == "/tmp/s")
    }
}
