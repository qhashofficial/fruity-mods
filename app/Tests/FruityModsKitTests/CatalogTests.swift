// Tests of the release catalog, the fetchers, the sha256 check and the app swap.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct CatalogTests {
    static let example = """
    { "catalog": 1, "updated": "2026-12-08T06:00:00Z",
      "app": {"version": "0.1.0", "commit": "1a2b3c4", "macos_min": "13.0", "abi": "0.2",
              "fl_builds": [{"build": "26.2.0.5708", "engine_sha256": "abc"}],
              "url": "FruityMods-0.1.0-macos-arm64.zip", "sha256": "aaaa", "size": 0},
      "mods": [{"id": "ara", "name": "ARA", "version": "0.1.0", "description": "…", "source": "bundled"},
               {"id": "example", "name": "Example", "version": "1.0.0", "description": "…", "author": "Someone", "api": "1.0",
                "fl_builds": ["26.2.0.5708"], "capabilities": ["raw"], "channel": "nightly",
                "url": "https://example.org/example-1.0.0.zip", "sha256": "eeee"}] }
    """

    var catalog: Catalog { try! JSONDecoder().decode(Catalog.self, from: Data(Self.example.utf8)) }

    @Test func specExampleDecodes() throws {
        #expect(catalog.app.flBuilds == [FLBuild(build: "26.2.0.5708", engineSHA256: "abc")])
        #expect(catalog.mods.map(\.id) == ["ara", "example"])
        #expect(catalog.mods[0].bundled && !catalog.mods[1].bundled)
        #expect(catalog.mods[1].capabilities == ["raw"])
        #expect(catalog.mods.map(\.channel) == [nil, "nightly"])
        #expect(try JSONDecoder().decode(Catalog.self, from: JSONEncoder().encode(catalog)) == catalog)   // the cache keeps it
    }

    @Test func availableByHash() {
        #expect(Updates.available(catalog: catalog, installedAppSHA: "bbbb", installed: [:]) == ["app"])
        #expect(Updates.available(catalog: catalog, installedAppSHA: "aaaa", installed: ["ara": "zzz", "example": "eeee"]) == [])
        #expect(Updates.available(catalog: catalog, installedAppSHA: "aaaa", installed: ["example": "ffff"]) == ["example"])  // nightly too
    }

    @Test func oneByteChangedFailsItsHash() throws {
        let dir = tempDir()
        write("release bytes", dir.appendingPathComponent("a.zip"))
        let good = sha256(Data("release bytes".utf8))
        #expect(try Updates.fetchVerified(LocalFetcher(folder: dir), name: "a.zip", sha256: good, to: dir.appendingPathComponent("dl")).lastPathComponent == "a.zip")
        write("release bytez", dir.appendingPathComponent("a.zip"))
        #expect(throws: FetchError.hashMismatch("a.zip")) {
            try Updates.fetchVerified(LocalFetcher(folder: dir), name: "a.zip", sha256: good, to: dir.appendingPathComponent("dl"))
        }
        #expect(!exists(dir.appendingPathComponent("dl/a.zip")))
    }

    @Test func localFetcherThrowsForMissing() {
        #expect(throws: FetchError.missing("none.zip")) { try LocalFetcher(folder: tempDir()).fetch("none.zip", to: tempDir()) }
    }

    @Test func githubUsesHTTPThenGh() throws {
        let dir = tempDir()
        var ghCalls: [[String]] = []
        var asked: [URL] = []
        let ok = GitHubFetcher(repo: "o/r", http: { url, file in asked.append(url); write("z", file); return 200 }, gh: { ghCalls.append($0) })
        _ = try ok.fetch("catalog.json", to: dir)
        #expect(asked == [URL(string: "https://github.com/o/r/releases/latest/download/catalog.json")!])
        #expect(ghCalls.isEmpty)
        let missing = GitHubFetcher(repo: "o/r", http: { _, _ in 404 }, gh: { args in ghCalls.append(args); write("z", dir.appendingPathComponent("catalog.json")) })
        _ = try missing.fetch("catalog.json", to: dir)
        #expect(ghCalls == [["release", "download", "--repo", "o/r", "--pattern", "catalog.json", "--dir", dir.path, "--clobber"]])
        #expect(throws: FetchError.http(500, "catalog.json")) { try GitHubFetcher(repo: "o/r", http: { _, _ in 500 }, gh: { _ in }).fetch("catalog.json", to: dir) }
    }

    @Test func replaceAppSwapsOrLeavesTheOld() throws {
        let dir = tempDir()
        let app = dir.appendingPathComponent("Fruity Mods.app")
        write("old", app.appendingPathComponent("Contents/Info.plist"))
        let new = dir.appendingPathComponent("unpacked/Fruity Mods.app")
        write("new", new.appendingPathComponent("Contents/Info.plist"))
        try Updates.replaceApp(with: new, at: app)
        #expect(read(app.appendingPathComponent("Contents/Info.plist")) == "new")
        #expect(throws: (any Error).self) { try Updates.replaceApp(with: dir.appendingPathComponent("gone.app"), at: app) }
        #expect(read(app.appendingPathComponent("Contents/Info.plist")) == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["Fruity Mods.app", "unpacked"])
    }
}
