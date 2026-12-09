// The loader's gate as the app evaluates it on disk, with the platform's refusal texts.
import Foundation

/// The loader's gate, rules 1 to 8 of "The gate" in sdk/README.md, with the same texts as the platform (both are
/// tested on `tests/shared_cases.json`). nil: the mod may load. Rule 9 (the dylib opens and its start returns 0) only
/// FL can answer: the run state tells it.
public func gateRefusal(manifest: [String: JSONValue]?, folder: String, flBuild: String, disabled: [String], loaded: Set<String>,
                        platformVersion: String, abi: String, internalABI: String) -> String? {
    guard let m = manifest else { return "no mod.json" }
    let id = m["id"]?.string ?? "?"
    if id.range(of: "^[a-z][a-z0-9_]{1,23}$", options: .regularExpression) == nil { return "its id \(id) isn't a valid mod id" }
    if id != folder { return "its id \(id) isn't the folder's name" }
    if disabled.contains(id) { return "turned off" }
    let api = m["api"]?.string ?? "?"
    if !apiFits(api, abi) { return "needs Fruity Mods API \(api), this is \(abi)" }
    if let minimum = m["platform"]?.string, compareVersions(minimum, platformVersion) > 0 {
        return "needs Fruity Mods \(minimum) or later, this is \(platformVersion)"
    }
    if let pinned = m["internal_abi"]?.string, pinned != internalABI { return "built for another Fruity Mods build: update it" }
    let builds = m["fl_builds"]?.array?.compactMap(\.string) ?? []
    let raw = m["capabilities"]?.array?.contains(.string("raw")) ?? false
    if raw && builds.isEmpty { return "uses FL internals but lists no FL builds" }
    if !builds.isEmpty && !flBuild.isEmpty && !builds.contains(flBuild) {
        return "made for FL \(builds.joined(separator: ", ")), this is FL \(flBuild)"
    }
    for dep in m["depends"]?.array?.compactMap(\.string) ?? [] where !loaded.contains(dep) {
        return "needs the mod \(dep), which isn't loaded"
    }
    return nil
}

/// Whether a mod built for API `api` runs on a platform with API `abi`: while the major is 0 the minor must match
/// exactly; from 1.0 the same major and the platform's minor at least the mod's.
func apiFits(_ api: String, _ abi: String) -> Bool {
    let a = api.split(separator: ".").compactMap { Int($0) }, p = abi.split(separator: ".").compactMap { Int($0) }
    guard a.count == 2, p.count == 2, a[0] == p[0] else { return false }
    return p[0] == 0 ? a[1] == p[1] : p[1] >= a[1]
}

/// Numeric comparison of dotted versions ("0.10.0" > "0.9.1"); missing parts count as 0.
public func compareVersions(_ a: String, _ b: String) -> Int {
    let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(x.count, y.count) {
        let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
        if l != r { return l < r ? -1 : 1 }
    }
    return 0
}

/// The gate for a manifest as parsed JSON of any kind: JSON that isn't an object is refused as the platform does.
public func gateRefusal(manifestValue: JSONValue?, folder: String, flBuild: String, disabled: [String], loaded: Set<String>,
                        platformVersion: String, abi: String, internalABI: String) -> String? {
    if let value = manifestValue, value != .null, value.object == nil { return "mod.json isn't a JSON object" }  // null: no file
    return gateRefusal(manifest: manifestValue?.object, folder: folder, flBuild: flBuild, disabled: disabled, loaded: loaded,
                       platformVersion: platformVersion, abi: abi, internalABI: internalABI)
}

/// Reads a mod folder's `mod.json` for the gate: nil when it is missing or not JSON, else the object, or the
/// refusal for JSON that isn't an object.
func readManifestObject(_ url: URL) -> (object: [String: JSONValue]?, refusal: String?) {
    guard let value = try? JSONValue.read(url) else { return (nil, "no mod.json") }
    guard let object = value.object else { return (nil, "mod.json isn't a JSON object") }
    return (object, nil)
}
