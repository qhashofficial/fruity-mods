// The Settings screen: the Fruity Mods page, then a page for each installed mod with settings.
import AppKit
import FruityModsKit
import SwiftUI

/// Fruity Mods first, then each installed mod with settings: the same pages as FL's `Mods > Settings…`.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var page = "platform"

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Settings", subtitle: "Shared with FL Studio: a change here reaches a running FL Studio at once.")
            Divider().overlay(Theme.line)
            HStack(spacing: 0) {
                List(selection: Binding(get: { page }, set: { page = $0 ?? "platform" })) {
                    Label("Fruity Mods", systemImage: "gearshape").tag("platform")
                    ForEach(model.mods.filter { !($0.manifest.settings ?? []).filter { $0.type != "hidden" }.isEmpty }) { m in
                        Label(m.manifest.name, systemImage: "puzzlepiece.extension").tag(m.id)
                    }
                }
                .listItemTint(Theme.kiwi)
                .scrollContentBackground(.hidden)
                .frame(width: 210)
                Divider().overlay(Theme.line)
                if page == "platform" {
                    PlatformPage()
                } else if let m = model.mods.first(where: { $0.id == page }) {
                    Form {
                        Section(m.manifest.name) { ForEach((m.manifest.settings ?? []).filter { $0.type != "hidden" }) { SettingRowView(row: $0) } }
                    }
                    .formStyle(.grouped).scrollContentBackground(.hidden)
                }
            }
        }
    }
}

/// The Fruity Mods page: FL Studio, project backups, updates, logging, then any other row platform.json declares.
private struct PlatformPage: View {
    @EnvironmentObject var model: AppModel

    /// The platform's rows as platform.json declares them; these stand in for keys an older platform.json lacks.
    static let fallback: [SettingRow] = [
        SettingRow(key: "platform.backup_on_open", label: "Back up projects when they are opened", type: "bool", default: .bool(true),
                   help: "FL Studio with mods copies a project before opening it. A failed copy never stops the project from opening."),
        SettingRow(key: "platform.backup_keep", label: "Backups kept per project", type: "choice", default: .string("10"),
                   options: [["5", "5"], ["10", "10"], ["25", "25"], ["50", "50"], ["0", "All"]]),
        SettingRow(key: "log_level", label: "Log detail", type: "choice", default: .string("info"),
                   options: [["info", "Normal"], ["debug", "Detailed, for finding problems"]]),
    ]
    /// The app's own rows, which platform.json doesn't declare.
    static let app: [SettingRow] = [
        SettingRow(key: "app.channel", label: "Update channel", type: "choice", default: .string("stable"),
                   options: [["stable", "Stable releases"], ["local", "Local build"]]),
        SettingRow(key: "app.auto_check", label: "Check for updates automatically", type: "bool", default: .bool(true)),
        SettingRow(key: Nightly.key, label: "Nightly mods", type: "bool", default: .bool(false),
                   help: "Library also lists mods that are still in development. They can change or break with any update."),
    ]

    /// The installed platform's row for `key`, else the fallback's.
    func row(_ key: String) -> SettingRow {
        model.platform?.settings.first { $0.key == key } ?? Self.fallback.first { $0.key == key }!
    }

    var body: some View {
        Form {
            Section("FL Studio") {
                LabeledContent {
                    HStack {
                        if model.settings["app.fl_app"]?.string != nil {
                            Button("Find automatically") { try? model.store.remove("app.fl_app"); model.reload() }
                        }
                        Button("Choose…") { model.chooseFL() }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.fl?.name ?? "Not found")
                        Text(model.fl.map { ($0.url.path as NSString).abbreviatingWithTildeInPath } ?? "Choose the FL Studio app to start with mods")
                            .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                }
                if let fl = model.fl {
                    LabeledContent("Build") {
                        HStack(spacing: 6) {
                            let ok = model.platform.map { fl.supported(by: $0) } ?? false
                            LED(color: ok ? Theme.led : Theme.signal)
                            Text(ok ? "\(fl.build), supported" : model.platform.flatMap { fl.unsupportedReason($0) } ?? fl.build)
                        }
                    }
                }
            }
            Section("Project backups") {
                SettingRowView(row: row("platform.backup_on_open"))
                SettingRowView(row: row("platform.backup_keep"))
                LabeledContent {
                    Button("Show in Finder") { reveal(model.paths.projectBackups) }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Backups folder")
                        Text((model.paths.projectBackups.path as NSString).abbreviatingWithTildeInPath).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                }
            }
            Section("Updates") {
                SettingRowView(row: Self.app[0])
                if model.settings["app.channel"]?.string == "local" {
                    LabeledContent {
                        Button("Choose…") { chooseBuildFolder() }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Build folder")
                            Text(model.settings["app.local_catalog"]?.string.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "A folder with catalog.json, such as dist/ of a checkout")
                                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                        }
                    }
                }
                SettingRowView(row: Self.app[1])
                SettingRowView(row: Self.app[2])
            }
            Section("Logging") { SettingRowView(row: row("log_level")) }
            let known = Set(Self.fallback.compactMap(\.key))
            let more = (model.platform?.settings ?? []).filter { $0.type != "hidden" && !known.contains($0.key ?? "") }
            if !more.isEmpty { Section("More") { ForEach(more) { SettingRowView(row: $0) } } }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func chooseBuildFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a folder holding catalog.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.set("app.local_catalog", .string(url.path))
    }
}

/// Shows `url` in Finder, or opens its folder while it doesn't exist yet.
func reveal(_ url: URL) {
    if FileManager.default.fileExists(atPath: url.path) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    } else {
        NSWorkspace.shared.open(url.deletingLastPathComponent())
    }
}
