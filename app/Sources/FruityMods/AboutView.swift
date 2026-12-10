// The About screen.
import AppKit
import FruityModsKit
import SwiftUI

/// Versions, the tail of FL's log or the app's log with a filter, diagnostics to copy, uninstall.
struct AboutView: View {
    @EnvironmentObject var model: AppModel
    @State private var filter = ""
    @State private var showManager = false
    @State private var confirmUninstall = false
    @State private var lines: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fruity Mods").font(.system(size: 24, weight: .semibold))
                    Text("Mods for FL Studio, started beside your usual FL Studio.").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Button("Copy diagnostics") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.diagnostics, forType: .string)
                        model.say("Diagnostics copied")
                    }
                    Button("Uninstall…", role: .destructive) { confirmUninstall = true }
                }
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 18)

            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                version("App", "\(System.appVersion)" + (System.appCommit.isEmpty ? "" : ", build \(System.appCommit)"))
                version("Platform", model.platform.map { "\($0.version), build \($0.commit)" } ?? "Not installed")
                version("Mod API", model.platform?.abi ?? "?")
                version("FL Studio", model.fl.map { "\($0.build)" } ?? "Not found")
                version("Running with mods", model.running.map { "Yes, pid \($0.pid), since \(relative($0.started) ?? $0.started)" } ?? "No")
            }
            .padding(.horizontal, 28).padding(.bottom, 18)

            Divider().overlay(Theme.line)
            HStack(spacing: 12) {
                Picker("", selection: $showManager) {
                    Text("FL Studio log").tag(false)
                    Text("App log").tag(true)
                }
                .pickerStyle(.segmented).tint(Theme.kiwiDeep).labelsHidden().frame(width: 220)
                TextField("Filter", text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Spacer()
                Button("Reveal log") { reveal(logFile) }
            }
            .padding(.horizontal, 28).padding(.vertical, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    let shown = filter.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(filter) }
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, line in
                            Text(line).font(.system(size: 11, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(line.contains("FAIL") || line.localizedCaseInsensitiveContains("error") || line.contains("refused") ? Theme.signal : Theme.text.opacity(0.85))
                                .textSelection(.enabled).id(i)
                        }
                        if shown.isEmpty {
                            Text(lines.isEmpty ? "The log is empty: it fills when FL Studio runs with mods." : "No line matches.")
                                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.black.opacity(0.25))
                .onChange(of: lines) { _ in proxy.scrollTo(lines.count - 1, anchor: .bottom) }
            }
        }
        .onAppear(perform: load)
        .onChange(of: showManager) { _ in load() }
        .confirmationDialog("Uninstall Fruity Mods?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { model.uninstall() }
        } message: {
            Text("Removes the app, the platform and the mods. Your settings, mod data and project backups stay.")
        }
    }

    var logFile: URL { showManager ? model.paths.managerLog : model.paths.logFile }

    func load() { lines = model.logTail(logFile) }

    @ViewBuilder func version(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Text(value).font(.system(size: 12)).textSelection(.enabled)
        }
    }
}
