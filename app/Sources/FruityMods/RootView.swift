// The window's layout (the sidebar with the launch button, the banners, the current screen) and the Launch screen.
import FruityModsKit
import SwiftUI

/// The window: the sidebar, the banners over the current screen, the notices.
struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(AppModel.Screen.allCases, selection: Binding(get: { model.screen }, set: { if let s = $0 { model.screen = s } })) { screen in
                Label(screen.title, systemImage: screen.icon).tag(screen)
                    .badge(screen == .library && !model.updates.isEmpty ? model.updates.count : 0)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 212, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarLaunch().padding(12) }
        } detail: {
            VStack(spacing: 0) {
                if model.migrationPending { MigrationBanner() }
                ForEach(model.crashes.prefix(1), id: \.pid) { CrashBanner(record: $0) }
                Group {
                    switch model.screen {
                    case .launch: LaunchView()
                    case .library: LibraryView()
                    case .projects: ProjectsView()
                    case .settings: SettingsView()
                    case .about: AboutView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(Theme.base)
            .overlay(alignment: .bottom) { NoticeView() }
            .navigationTitle(model.screen.title)
        }
    }
}

/// The launch action, always in sight at the bottom of the sidebar.
struct SidebarLaunch: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.launch() } label: {
                Label(model.running == nil ? "Launch FL Studio" : "Bring forward", systemImage: model.running == nil ? "play.fill" : "macwindow")
            }
            .buttonStyle(LaunchPadStyle(compact: true))
            .disabled(model.launchBlocker != nil)
            .help(model.launchBlocker?.localizedDescription ?? "FL Studio with mods, beside your usual FL Studio")
            HStack(spacing: 6) {
                LED(color: model.running != nil ? Theme.led : model.launchBlocker == nil ? Theme.led : Theme.signal,
                    lit: model.running != nil || model.launchBlocker == nil)
                Text(statusLine).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(2)
            }
        }
    }

    var statusLine: String {
        if let r = model.running { return "Running with mods, pid \(r.pid)" }
        if let blocker = model.launchBlocker {
            switch blocker {
            case .flMissing: return "FL Studio not found"
            case .platformMissing: return "Platform not installed"
            case .unsupportedBuild(let b): return "FL Studio \(b) not supported"
            case .migrationPending: return "FL Mods waits to be moved over"
            }
        }
        return "FL Studio \(model.fl?.build ?? "") ready"
    }
}

/// An `FL Mods` install still in place: it is moved over only when the user agrees (AppModel.migrate asks first).
struct MigrationBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.right.circle.fill").foregroundStyle(Theme.kiwi)
            VStack(alignment: .leading, spacing: 2) {
                Text("FL Mods is still installed").font(.system(size: 13, weight: .semibold))
                Text("Move it over to start FL Studio with mods: your settings come along.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Button("Move FL Mods Over…") { model.migrate() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Theme.kiwi.opacity(0.10))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.kiwi.opacity(0.3)).frame(height: 1) }
    }
}

/// A modded FL that ended without removing its run file, until dismissed.
struct CrashBanner: View {
    @EnvironmentObject var model: AppModel
    let record: RunState

    var body: some View {
        let crash = record.crashText
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.signal)
            VStack(alignment: .leading, spacing: 2) {
                Text(crash.text).font(.system(size: 13, weight: .semibold))
                Text(crash.culprit == nil ? "The log in About may say why." : "Turning that mod off lets FL Studio start with the others.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if let id = crash.culprit, model.mods.contains(where: { $0.id == id && $0.enabled }) {
                Button("Turn \(model.name(id)) off") { model.turnOff(id, dismissing: record) }
            }
            Button("Dismiss") { model.dismiss(record) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Theme.signal.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.signal.opacity(0.35)).frame(height: 1) }
    }
}

/// The current notice, at the bottom of the window.
struct NoticeView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let notice = model.notice {
            HStack(spacing: 8) {
                Image(systemName: notice.error ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(notice.error ? Theme.signal : Theme.led)
                Text(notice.text).font(.system(size: 13))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line))
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The first screen: the launch pad, what it will start, and the latest projects.
struct LaunchView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.running == nil ? "Start FL Studio with mods" : "FL Studio is running with mods")
                        .font(.system(size: 30, weight: .bold))
                    Text("Fruity Mods opens a second FL Studio beside your usual one, with your own settings, plug-ins and "
                         + "projects. Your usual FL Studio and its files stay exactly as they are.")
                        .font(.system(size: 14)).foregroundStyle(Theme.secondary).frame(maxWidth: 560, alignment: .leading)
                }
                HStack(spacing: 16) {
                    Button { model.launch() } label: {
                        Label(model.running == nil ? "Launch FL Studio with mods" : "Bring FL Studio forward",
                              systemImage: model.running == nil ? "play.fill" : "macwindow")
                    }
                    .buttonStyle(LaunchPadStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.launchBlocker != nil)
                    if let blocker = model.launchBlocker {
                        Text(blocker.localizedDescription.prefix(1).uppercased() + blocker.localizedDescription.dropFirst())
                            .font(.system(size: 13)).foregroundStyle(Theme.signal).frame(maxWidth: 300, alignment: .leading)
                    }
                }
                Readiness()
                RecentStrip()
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What Launch will start, one line each, lit when it is ready.
private struct Readiness: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(ok: model.fl != nil && model.launchBlocker != .unsupportedBuild(model.fl?.build ?? ""),
                title: model.fl?.name ?? "FL Studio",
                detail: flDetail, action: ("Change…", { model.screen = .settings }))
            Divider().overlay(Theme.line)
            row(ok: model.platform != nil, title: "Fruity Mods platform",
                detail: model.platform.map { "Version \($0.version), build \($0.commit), API \($0.abi)" } ?? "Not installed yet", action: nil)
            Divider().overlay(Theme.line)
            let on = model.mods.filter { $0.state == .on || ($0.state == .needsRestart && $0.enabled) }
            row(ok: !on.isEmpty, title: on.isEmpty ? "No mods turned on" : "Mods that load",
                detail: on.isEmpty ? "FL Studio starts as plain FL with an empty Mods menu" : on.map(\.manifest.name).formatted(.list(type: .and)),
                action: ("Library", { model.screen = .library }))
        }
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line))
        .frame(maxWidth: 640)
    }

    var flDetail: String {
        guard let fl = model.fl else { return "Not found in Applications or by Spotlight" }
        guard let platform = model.platform else { return "Build \(fl.build)" }
        return fl.supported(by: platform) ? "Build \(fl.build), supported" : (fl.unsupportedReason(platform) ?? "")
    }

    func row(ok: Bool, title: String, detail: String, action: (String, () -> Void)?) -> some View {
        HStack(spacing: 12) {
            LED(color: ok ? Theme.led : Theme.signal)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if let action { Button(action.0, action: action.1).buttonStyle(.plain).foregroundStyle(Theme.kiwi).font(.system(size: 12)) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// The latest projects, each one click from opening with mods.
private struct RecentStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !model.recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent projects").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("All projects") { model.screen = .projects }.buttonStyle(.plain).foregroundStyle(Theme.kiwi).font(.system(size: 12))
                }
                ForEach(model.recent.prefix(4)) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: "waveform").foregroundStyle(Theme.kiwi).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(projectName(entry.path)).font(.system(size: 13))
                            Text(folderName(entry.path)).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Open with mods") { model.launch(project: entry.path) }.disabled(model.launchBlocker != nil)
                    }
                }
            }
            .frame(maxWidth: 640)
        }
    }
}

/// A project's file name without its extension.
func projectName(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
/// A project's folder, with ~ for the home folder.
func folderName(_ path: String) -> String { ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }
