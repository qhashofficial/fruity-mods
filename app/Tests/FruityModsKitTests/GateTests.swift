// Tests of the gate on the shared cases, version comparison, manifests and JSON values.
import Foundation
import Testing
@testable import FruityModsKit

@Suite struct GateTests {
    /// Every gate case of tests/shared_cases.json; a failure names the case.
    @Test func sharedCasesMatch() throws {
        let cases = try sharedCases()
        let platform = try #require(cases["platform"]?.object)
        let gate = try #require(cases["gate"]?.array)
        #expect(gate.count > 10)
        for c in gate {
            let p = c["platform"]?.object ?? platform
            let name = c["name"]?.string ?? "?"
            let got = gateRefusal(manifestValue: c["manifest"], folder: c["folder"]?.string ?? "",
                                  flBuild: p["fl_build"]?.string ?? "", disabled: c["disabled"]?.array?.compactMap(\.string) ?? [],
                                  loaded: Set(c["loaded"]?.array?.compactMap(\.string) ?? []),
                                  platformVersion: p["version"]?.string ?? "", abi: p["abi"]?.string ?? "",
                                  internalABI: p["internal_abi"]?.string ?? "")
            #expect(got == c["refusal"]?.string, "case \(name)")
        }
    }

    @Test func notAnObject() throws {
        let dir = tempDir()
        write("[1, 2]", dir.appendingPathComponent("mod.json"))
        #expect(readManifestObject(dir.appendingPathComponent("mod.json")).refusal == "mod.json isn't a JSON object")
        write("{not json", dir.appendingPathComponent("mod.json"))
        #expect(readManifestObject(dir.appendingPathComponent("mod.json")).refusal == "no mod.json")
        #expect(readManifestObject(dir.appendingPathComponent("none.json")).refusal == "no mod.json")
    }

    @Test func versions() {
        #expect(compareVersions("0.10.0", "0.9.1") == 1)
        #expect(compareVersions("0.1", "0.1.0") == 0)
        #expect(compareVersions("1.0.0", "1.0.1") == -1)
    }

    @Test func manifestDecodes() throws {
        let dir = tempDir()
        write("""
        {"manifest": 1, "id": "radial", "name": "Radial Tools", "version": "0.1.0", "api": "0.2", "internal_abi": "abc",
         "fl_builds": ["26.2.0.5708"], "objc_prefix": "FMRadial", "order": 30, "extra": {"kept": true},
         "settings": [{"key": "radial.trigger", "label": "Opens with", "type": "choice", "default": "ctrl+middle",
                       "options": [["ctrl+middle", "Ctrl + middle button"], [5, "Five"]]},
                      {"key": "_x", "type": "hidden", "default": 1}]}
        """, dir.appendingPathComponent("mod.json"))
        let m = try Manifest.read(dir.appendingPathComponent("mod.json"))
        #expect(m.internalABI == "abc")
        #expect(m.flBuilds == ["26.2.0.5708"])
        #expect(m.loadOrder == 30)
        #expect(m.libraryName == "radial.dylib")
        #expect(m.settings?[0].options?[1] == ["5", "Five"])
        #expect(m.settings?[1].label == "")
    }

    @Test func jsonKeepsBoolsAndNumbersApart() throws {
        let v = try JSONValue.parse(Data(#"{"a": true, "b": 1, "c": 1.5, "d": null, "e": "x"}"#.utf8))
        #expect(v["a"] == .bool(true))
        #expect(v["b"] == .number(1))
        #expect(v["d"] == .null)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(#"[true, 1, "s"]"#.utf8))
        #expect(decoded == .array([.bool(true), .number(1), .string("s")]))
        #expect(String(decoding: try JSONValue.number(10).data(), as: UTF8.self) == "10")
    }
}
