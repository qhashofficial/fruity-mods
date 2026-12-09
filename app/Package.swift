// swift-tools-version: 5.9
// Fruity Mods.app: FruityModsKit holds all logic (tested, no UI); FruityMods is the SwiftUI window and the CLI.
import PackageDescription

let package = Package(
    name: "FruityMods",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "FruityModsKit"),
        .executableTarget(name: "FruityMods", dependencies: ["FruityModsKit"]),
        .testTarget(name: "FruityModsKitTests", dependencies: ["FruityModsKit"], exclude: ["Fixtures"]),
    ]
)
