// Helpers for the Kit's tests: temporary folders, a fake FL Studio, fake bundles and manifests.
import Foundation
@testable import FruityModsKit

/// A new empty folder under the temporary directory, removed by the system later.
func tempDir(_ name: String = "fm") -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

/// The repository's root (this file is app/Tests/FruityModsKitTests/Support.swift).
let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
/// The tests' Fixtures folder (an FL reg.xml).
let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

/// `tests/shared_cases.json`: the cases the platform's loader and the app are both tested on.
func sharedCases() throws -> JSONValue {
    try JSONValue.read(repoRoot.appendingPathComponent("tests/shared_cases.json"))
}

/// Writes `text` to `url`, making its folder.
func write(_ text: String, _ url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}

func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

/// A fake FL Studio app: an Info.plist with FL's bundle id and the build, and an engine file with the given bytes.
func fakeFL(in dir: URL, name: String = "FL Studio 2026.app", build: String = "26.2.0.5708", engine: String = "engine") -> URL {
    let app = dir.appendingPathComponent(name)
    let plist: NSDictionary = ["CFBundleIdentifier": "com.image-line.flstudio", "CFBundleVersion": build, "CFBundleExecutable": "OsxFL"]
    try! FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Libs"), withIntermediateDirectories: true)
    plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
    write(engine, app.appendingPathComponent("Contents/Libs/FLEngine_x64.dylib"))
    return app
}

/// The sha256 of fakeFL's default engine bytes.
let engineHash = sha256(Data("engine".utf8))

/// A platform.json that supports one FL build.
func platformJSON(version: String = "0.1.0", commit: String = "1a2b3c4", build: String = "26.2.0.5708", hash: String = engineHash) -> String {
    """
    {"version": "\(version)", "commit": "\(commit)", "abi": "0.2", "internal_abi": "aaaaaaaaaaaa", "macos_min": "13.0",
     "fl_builds": [{"build": "\(build)", "engine_sha256": "\(hash)"}],
     "settings": [{"key": "platform.backup_on_open", "label": "Back up projects when they are opened", "type": "bool", "default": true}]}
    """
}

/// A first-party mod.json; `extra` goes in after the last field, starting with a comma.
func modJSON(_ id: String, name: String? = nil, version: String = "0.1.0", extra: String = "") -> String {
    #"{"manifest": 1, "id": "\#(id)", "name": "\#(name ?? id.capitalized)", "version": "\#(version)", "api": "0.2", "internal_abi": "aaaaaaaaaaaa"\#(extra)}"#
}

/// An app's Resources with the platform and the given mods.
func fakeBundle(_ dir: URL, mods: [String] = ["ara", "sync", "radial"]) -> URL {
    let res = dir.appendingPathComponent("Resources")
    write(platformJSON(), res.appendingPathComponent("platform/platform.json"))
    write("platform dylib", res.appendingPathComponent("platform/fruitymods.dylib"))
    for id in mods {
        write(modJSON(id), res.appendingPathComponent("mods/\(id)/mod.json"))
        write("\(id) dylib", res.appendingPathComponent("mods/\(id)/\(id).dylib"))
    }
    return res
}

/// Paths in `home` without environment variables.
func testPaths(_ home: URL) -> Paths { Paths(home: home, env: [:]) }
