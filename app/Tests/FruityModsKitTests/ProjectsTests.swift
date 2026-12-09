// Tests of recent projects (FL's list and the journal) and project backups.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct ProjectsTests {
    @Test func flListInOrder() {
        let mru = Projects.flMRU(regXML: fixtures.appendingPathComponent("reg.xml"), flMajor: 26)
        #expect(mru == ["/Users/x/Music/My Song.flp", "/Volumes/Ext/Live set.flp", "/Users/x/Música/Ünï \"Beat\" & more.flp"])
        #expect(Projects.flMRU(regXML: fixtures.appendingPathComponent("reg.xml"), flMajor: 25) == ["/Users/x/Old/old.flp"])
        #expect(Projects.flMRU(regXML: fixtures.appendingPathComponent("none.xml"), flMajor: 26) == [])
    }

    @Test func mergedJournalFirst() {
        let journal = [RecentEntry(path: "/a.flp", opened: "2026-12-08T05:00:00Z", backup: "/b/1.flp"),
                       RecentEntry(path: "/c.flp", opened: "2026-12-08T06:00:00Z"),
                       RecentEntry(path: "/a.flp", opened: "2026-12-07T06:00:00Z")]
        let m = Projects.merged(mru: ["/x.flp", "/a.flp", "/y.flp"], journal: journal)
        #expect(m.map(\.path) == ["/c.flp", "/a.flp", "/x.flp", "/y.flp"])
        #expect(m[1].backup == "/b/1.flp")
    }

    @Test func backupNamesMatchThePlatform() throws {
        let cases = try #require(try sharedCases()["backup_names"]?.array)
        #expect(cases.count >= 3)
        for c in cases {
            #expect(Projects.backupFolderName(project: c["path"]?.string ?? "") == c["folder"]?.string, "\(c["path"]?.string ?? "")")
        }
        #expect(Projects.backupFolderName(project: "/a/x.flp") != Projects.backupFolderName(project: "/b/x.flp"))
    }

    @Test func journalSurvivesOddPaths() throws {
        let home = tempDir()
        let paths = testPaths(home)
        let odd = "/Users/x/Música/Ünï \"q\" \\ v2.flp"
        try writeJSON([RecentEntry(path: odd, opened: "2026-12-08T06:00:00Z")], to: paths.recentFile)
        #expect(Projects.merged(mru: [odd], journal: Projects.journal(paths)).map(\.path) == [odd])
    }

    @Test func backupsNewestFirst() throws {
        let home = tempDir()
        let paths = testPaths(home)
        let dir = paths.projectBackups.appendingPathComponent(Projects.backupFolderName(project: "/p/Song.flp"))
        for n in ["2026-12-07 10.00.00.flp", "2026-12-08 06.00.00.flp", "2026-12-08 05.59.59.flp", "my copy.flp", "zz.flp", ".DS_Store"] {
            write("x", dir.appendingPathComponent(n))
        }
        let list = Projects.backups(paths, project: "/p/Song.flp")
        #expect(list.map(\.lastPathComponent) == ["2026-12-08 06.00.00.flp", "2026-12-08 05.59.59.flp", "2026-12-07 10.00.00.flp"])
        let date = try #require(Projects.backupDate(list[0]))
        #expect(Calendar.current.component(.hour, from: date) == 6)
        let copy = home.appendingPathComponent("restored.flp")
        try Projects.restoreCopy(list[0], to: copy)
        #expect(read(copy) == "x")
    }
}
