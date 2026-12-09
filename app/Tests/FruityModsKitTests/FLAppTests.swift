// Tests of finding FL Studio apps and telling whether one is supported.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct FLAppTests {
    @Test func findsEachAppOnce() {
        let dir = tempDir()
        let app = fakeFL(in: dir)
        write("x", dir.appendingPathComponent("FL Studio Old.app/Contents/Info.plist"))   // not FL: no engine, no bundle id
        let found = FLApp.find(searchDirs: [dir], spotlight: { [app, URL(fileURLWithPath: "/nonexistent/FL.app")] })
        #expect(found.count == 1)
        #expect(found.first?.url.path == app.path)
        #expect(found.first?.build == "26.2.0.5708")
        #expect(found.first?.engineSHA256 == engineHash)
        #expect(found.first?.major == 26)
    }

    @Test func supportNeedsBuildAndEngine() throws {
        let dir = tempDir()
        let info = try JSONDecoder().decode(PlatformInfo.self, from: Data(platformJSON().utf8))
        #expect(FLApp(url: fakeFL(in: dir))!.supported(by: info))
        let otherEngine = FLApp(url: fakeFL(in: dir, name: "FL Studio B.app", engine: "patched"))!
        #expect(!otherEngine.supported(by: info))
        #expect(otherEngine.unsupportedReason(info)?.contains("engine") == true)
        let otherBuild = FLApp(url: fakeFL(in: dir, name: "FL Studio C.app", build: "26.3.0.1"))!
        #expect(otherBuild.unsupportedReason(info) == "FL Studio 26.3.0.1 isn't supported by this Fruity Mods")
    }
}
