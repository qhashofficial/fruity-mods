// mod.json, platform.json and the settings rows they declare, as the app reads them.
import Foundation

/// One row of a settings page, as `mod.json` and `platform.json` declare it (sdk/docs/manifest.md, "Settings rows").
public struct SettingRow: Codable, Equatable, Identifiable {
    public var key: String?
    public var label: String
    /// `bool`, `text`, `color`, `choice`, `shortcut`, `section`, `action` or `hidden`.
    public var type: String
    public var `default`: JSONValue?
    public var help: String?
    /// `[[value, label], …]`; values are kept as text (a number in the manifest reads as its digits).
    public var options: [[String]]?
    /// The command an `action` row's button runs, or a `shortcut` row's command.
    public var command: String?
    /// An `action` row's button text.
    public var title: String?

    /// The key, or for a row without one (a section, an action) its type and title.
    public var id: String { key ?? "\(type):\(title ?? label)" }

    public init(key: String?, label: String, type: String, default: JSONValue? = nil, help: String? = nil,
                options: [[String]]? = nil, command: String? = nil, title: String? = nil) {
        self.key = key; self.label = label; self.type = type; self.default = `default`
        self.help = help; self.options = options; self.command = command; self.title = title
    }

    enum CodingKeys: String, CodingKey { case key, label, type, `default`, help, options, command, title }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decodeIfPresent(String.self, forKey: .key)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        type = try c.decode(String.self, forKey: .type)
        `default` = try c.decodeIfPresent(JSONValue.self, forKey: .default)
        help = try c.decodeIfPresent(String.self, forKey: .help)
        options = try c.decodeIfPresent([[JSONValue]].self, forKey: .options)?.map { $0.map(\.text) }
        command = try c.decodeIfPresent(String.self, forKey: .command)
        title = try c.decodeIfPresent(String.self, forKey: .title)
    }
}

/// A mod's `mod.json` (sdk/docs/manifest.md). Unknown fields are ignored.
public struct Manifest: Codable, Equatable {
    public var id, name, version: String
    public var description, author, homepage, api, platform, internalABI, library, objcPrefix, commit: String?
    /// `nightly` for a mod still in development (see `Nightly`); nil for a released one.
    public var channel: String?
    public var order: Int?
    public var flBuilds, capabilities, depends: [String]?
    public var settings: [SettingRow]?

    /// A manifest with the basics only, for a folder whose mod.json doesn't read.
    public init(id: String, name: String, version: String, description: String? = nil, api: String? = nil) {
        self.id = id; self.name = name; self.version = version; self.description = description; self.api = api
    }

    enum CodingKeys: String, CodingKey {
        case id, name, version, description, author, homepage, api, platform, library, commit, channel, order, capabilities, depends, settings
        case internalABI = "internal_abi", objcPrefix = "objc_prefix", flBuilds = "fl_builds"
    }

    /// Reads a mod.json; throws when it is missing or isn't a manifest (id, name and version are required).
    public static func read(_ url: URL) throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    }

    /// Still in development: `channel` is `nightly`.
    public var nightly: Bool { channel == "nightly" }

    /// The dylib's file name: `library`, else `<id>.dylib`.
    public var libraryName: String { library ?? "\(id).dylib" }
    /// The load rank: `order`, else 100. Lower loads first.
    public var loadOrder: Int { order ?? 100 }
}

/// An FL build the platform supports: its version and its engine's sha256.
public struct FLBuild: Codable, Equatable {
    public var build, engineSHA256: String
    public init(build: String, engineSHA256: String) { self.build = build; self.engineSHA256 = engineSHA256 }
    enum CodingKeys: String, CodingKey { case build, engineSHA256 = "engine_sha256" }
}

/// `platform/platform.json`: the platform's version, its API (`abi`), the internal ABI first-party mods must match, the
/// FL builds it supports and its settings rows.
public struct PlatformInfo: Codable, Equatable {
    public var version, commit, abi, internalABI, macosMin: String
    public var flBuilds: [FLBuild]
    public var settings: [SettingRow]

    public init(version: String, commit: String, abi: String, internalABI: String, macosMin: String = "13.0",
                flBuilds: [FLBuild], settings: [SettingRow] = []) {
        self.version = version; self.commit = commit; self.abi = abi; self.internalABI = internalABI
        self.macosMin = macosMin; self.flBuilds = flBuilds; self.settings = settings
    }

    enum CodingKeys: String, CodingKey {
        case version, commit, abi, settings
        case internalABI = "internal_abi", macosMin = "macos_min", flBuilds = "fl_builds"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(String.self, forKey: .version)
        commit = try c.decodeIfPresent(String.self, forKey: .commit) ?? ""
        abi = try c.decodeIfPresent(String.self, forKey: .abi) ?? "?"
        internalABI = try c.decodeIfPresent(String.self, forKey: .internalABI) ?? ""
        macosMin = try c.decodeIfPresent(String.self, forKey: .macosMin) ?? "13.0"
        flBuilds = try c.decodeIfPresent([FLBuild].self, forKey: .flBuilds) ?? []
        settings = try c.decodeIfPresent([SettingRow].self, forKey: .settings) ?? []
    }

    /// Reads a platform.json; throws when it is missing or has no version.
    public static func read(_ url: URL) throws -> PlatformInfo {
        try JSONDecoder().decode(PlatformInfo.self, from: Data(contentsOf: url))
    }
}
