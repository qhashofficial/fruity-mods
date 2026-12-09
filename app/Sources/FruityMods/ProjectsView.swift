// The Projects screen: recent projects and their backups.
import AppKit
import FruityModsKit
import SwiftUI

/// Recent projects: those opened with mods (the platform's journal) first, then FL Studio's own list. Paths are shown
/// as recorded: the app never looks inside Documents, Desktop or Downloads by itself (macOS would ask for access).
struct ProjectsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Projects", subtitle: "Open a recent project in FL Studio with mods, or bring back an earlier copy.")
            Divider().overlay(Theme.line)
            List {
                ForEach(model.recent) { ProjectRow(entry: $0) }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if model.recent.isEmpty {
                    VStack(spacing: 6) {
                        Text("No recent projects").font(.system(size: 14, weight: .semibold))
                        Text("Projects you open in FL Studio show up here.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
    }
}

/// One project: its folder, when it was opened with mods, its backups, Open with mods.
private struct ProjectRow: View {
    @EnvironmentObject var model: AppModel
    let entry: RecentEntry

    var body: some View {
        let backups = Projects.backups(model.paths, project: entry.path)
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.system(size: 15)).foregroundStyle(entry.opened != nil ? Theme.fruit : Theme.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(projectName(entry.path)).font(.system(size: 13, weight: .semibold))
                Text(folderName(entry.path)).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 16)
            Text(detail(backups.count)).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
            Menu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)]) }
                if !backups.isEmpty {
                    Divider()
                    Section("Backups") {
                        ForEach(backups.prefix(12), id: \.self) { backup in
                            Menu(backupTitle(backup)) {
                                Button("Restore as a copy…") { restore(backup) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                            }
                        }
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Show in Finder, backups")
            Button("Open with mods") { model.launch(project: entry.path) }
                .disabled(model.launchBlocker != nil)
        }
        .padding(.vertical, 6)
    }

    func detail(_ backups: Int) -> String {
        var parts: [String] = []
        if let when = relative(entry.opened) { parts.append("Opened with mods \(when)") }
        if backups > 0 { parts.append(backups == 1 ? "1 backup" : "\(backups) backups") }
        return parts.isEmpty ? "In FL Studio's recent list" : parts.joined(separator: ", ")
    }

    func backupTitle(_ backup: URL) -> String {
        guard let date = Projects.backupDate(backup) else { return backup.lastPathComponent }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(uiLocale))
    }

    /// Writes the backup only where the save panel points; the project itself is never replaced without the user
    /// choosing its name there.
    func restore(_ backup: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(projectName(entry.path)) (restored).flp"
        panel.message = "Save a copy of the backup from \(backupTitle(backup))"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Projects.restoreCopy(backup, to: url)
            model.say("Saved \(url.lastPathComponent)")
        } catch { model.fail(error) }
    }
}
