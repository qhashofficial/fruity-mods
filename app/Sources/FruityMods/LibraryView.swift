// The Library screen and its parts: installed mods with their switches, states and settings, mods to install, updates.
import FruityModsKit
import SwiftUI

/// The Library screen: the Installed, Available and Updates tabs.
struct LibraryView: View {
    enum Tab: String, CaseIterable { case installed = "Installed", available = "Available", updates = "Updates" }
    @EnvironmentObject var model: AppModel
    @State private var tab: Tab = .installed
    @State private var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Library", subtitle: "Turn mods on and off. FL Studio applies changes the next time it starts.") {
                Button { model.checkForUpdates() } label: {
                    if model.checking { ProgressView().controlSize(.small) } else { Label("Check for updates", systemImage: "arrow.clockwise") }
                }
                .disabled(model.checking)
            }
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Text(t == .updates && !model.updates.isEmpty ? "Updates (\(model.updates.count))" : t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .tint(Theme.kiwiDeep)
            .labelsHidden()
            .frame(maxWidth: 360)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.bottom, 14)
            Divider().overlay(Theme.line)
            switch tab {
            case .installed: installed
            case .available: availableList
            case .updates: updatesList
            }
        }
        .onAppear { if selection == nil { selection = model.mods.first?.id } }
    }

    private var installed: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.mods) { ModRow(status: $0).tag($0.id) }
                }
                .scrollContentBackground(.hidden)
                .overlay { if model.mods.isEmpty { empty("No mods installed", "Install one from Available.") } }
                Divider().overlay(Theme.line)
                PlatformLine()
            }
            .frame(width: 330)
            .background(Theme.base)
            Divider().overlay(Theme.line)
            if let id = selection, let status = model.mods.first(where: { $0.id == id }) {
                ModDetail(status: status)
            } else {
                empty("Select a mod", "Its description, state and settings show here.")
            }
        }
    }

    private var availableList: some View {
        List {
            ForEach(model.available, id: \.id) { m in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "puzzlepiece.extension.fill").font(.system(size: 18)).foregroundStyle(Theme.kiwi).frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(m.name).font(.system(size: 14, weight: .semibold))
                            if m.nightly { NightlyTag() }
                        }
                        Text(m.description ?? "").font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                        Text("Version \(m.version), comes with Fruity Mods").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button("Install") { model.install(m.id) }
                }
                .padding(.vertical, 8)
            }
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if model.available.isEmpty {
                if model.nightlyHidden {
                    empty("Every released mod is installed", "Mods still in development show here when Nightly mods is on in Settings.")
                } else {
                    empty("Every mod is installed", "Mods from other people will be listed here later.")
                }
            }
        }
    }

    private var updatesList: some View {
        List {
            if model.updates.contains("app"), let app = model.catalog?.app {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.kiwi).frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Fruity Mods \(app.version), build \(app.commit)").font(.system(size: 14, weight: .semibold))
                        Text("Updates the app, the platform and the mods that come with it, together.")
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        Text("Installed: build \(model.platform?.commit ?? "none")").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button("Update") { model.update() }.disabled(model.checking)
                }
                .padding(.vertical, 8)
            }
        }
        .scrollContentBackground(.hidden)
        .overlay { if model.updates.isEmpty { empty("Everything is up to date", model.catalog.map { "Last checked against the catalog of \($0.updated.prefix(10))." } ?? "Check for updates to compare with the latest release.") } }
    }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The mark of a mod still in development (`"channel": "nightly"` in its mod.json).
private struct NightlyTag: View {
    var body: some View {
        Text("Nightly").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Theme.secondary.opacity(0.6)))
            .help("Still in development: it can change or break with any update")
    }
}

/// One installed mod: its LED, its state and its switch.
private struct ModRow: View {
    @EnvironmentObject var model: AppModel
    let status: ModStatus

    var body: some View {
        HStack(spacing: 10) {
            LED(color: Theme.color(status.state), lit: status.state != .off)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(status.manifest.name).font(.system(size: 13, weight: .semibold))
                    if status.manifest.nightly { NightlyTag() }
                }
                Text(Theme.words(status.state, reason: status.reason)).font(.system(size: 11))
                    .foregroundStyle(status.state == .off ? Theme.secondary : Theme.color(status.state))
            }
            Spacer()
            Toggle("", isOn: Binding(get: { status.enabled }, set: { model.setEnabled(status.id, $0) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Theme.kiwi)
                .help(status.enabled ? "Turn \(status.manifest.name) off" : "Turn \(status.manifest.name) on")
        }
        .padding(.vertical, 5)
    }
}

/// The platform's own line under the list: its version and whether the chosen FL is supported.
private struct PlatformLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: 8) {
            LED(color: model.platform != nil && model.launchBlocker == nil || model.running != nil ? Theme.led : Theme.signal)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.platform.map { "Fruity Mods platform \($0.version)" } ?? "Platform not installed").font(.system(size: 12, weight: .medium))
                Text(flText).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
    var flText: String {
        guard let fl = model.fl else { return "FL Studio not found" }
        guard let p = model.platform else { return "FL Studio \(fl.build)" }
        return fl.supported(by: p) ? "Build \(p.commit), FL Studio \(fl.build) supported" : "FL Studio \(fl.build) not supported"
    }
}

/// The selected mod: its description, state, switch, settings and Remove.
private struct ModDetail: View {
    @EnvironmentObject var model: AppModel
    let status: ModStatus
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(status.manifest.name).font(.system(size: 22, weight: .semibold))
                        Text(version).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        if status.manifest.nightly { NightlyTag() }
                        Spacer()
                    }
                    if let d = status.manifest.description, !d.isEmpty {
                        Text(d).font(.system(size: 13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        LED(color: Theme.color(status.state), lit: status.state != .off)
                        Text(stateLine).font(.system(size: 12)).foregroundStyle(status.state == .off ? Theme.secondary : Theme.color(status.state))
                    }
                }
                .padding(.vertical, 6)
                Toggle(isOn: Binding(get: { status.enabled }, set: { model.setEnabled(status.id, $0) })) {
                    Text("Load when FL Studio starts")
                }
                .toggleStyle(.switch).tint(Theme.kiwi)
            }
            let rows = (status.manifest.settings ?? []).filter { $0.type != "hidden" }
            if !rows.isEmpty {
                Section("Settings") { ForEach(rows) { SettingRowView(row: $0) } }
            }
            Section {
                if let author = status.manifest.author, !author.isEmpty { LabeledContent("Made by", value: author) }
                LabeledContent("Remove from this Mac") { Button("Remove…", role: .destructive) { confirmRemove = true } }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .confirmationDialog("Remove \(status.manifest.name)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { model.remove(status.id) }
        } message: {
            Text("Its settings stay, so installing it again brings them back. A running FL Studio keeps it until it quits."
                 + (status.manifest.nightly ? " As a nightly mod, it shows in Available only while Nightly mods is on." : ""))
        }
    }

    var version: String {
        "Version \(status.manifest.version)" + ((status.manifest.commit ?? "").isEmpty ? "" : ", build \(status.manifest.commit!)")
    }

    var stateLine: String {
        let words = Theme.words(status.state, reason: status.reason)
        switch status.state {
        case .on: return model.running == nil ? "On: FL Studio loads it at its next start" : "On: loaded in the running FL Studio"
        case .off: return "Off: FL Studio doesn't load it"
        default: return status.reason.isEmpty ? words : "\(words): \(status.reason)"
        }
    }
}
