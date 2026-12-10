// The SwiftUI app and its window, and the look every screen shares: colors, LEDs, screen headers, the launch button.
import AppKit
import FruityModsKit
import SwiftUI

/// The window app; main.swift starts it when no command is given.
struct FruityModsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Fruity Mods", id: "main") {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(Theme.kiwi)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.screen = .settings }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// A dark, regular app in front; with FRUITYMODS_SNAPSHOT set it draws the window into that PNG and quits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let path = ProcessInfo.processInfo.environment["FRUITYMODS_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { Self.snapshot(to: path) }
        }
    }

    /// The docs' screenshots (app/tools/screenshots.sh): the window drawn into a PNG by the app itself, so no screen
    /// recording permission is needed; then quit.
    static func snapshot(to path: String) {
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
           let frame = window.contentView?.superview,
           let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// The kiwi icon's world: its near-black tile for the panels, the flesh's green for what you act on (the Launch pad,
/// switches, links), a mixer-LED green for what is on and works, a signal red for what doesn't, a cool blue for
/// "after a restart".
enum Theme {
    static let base = Color(hex: 0x16181C)
    static let raised = Color(hex: 0x22252B)
    static let line = Color(hex: 0x33373F)
    static let text = Color(hex: 0xE4E7EB)
    static let secondary = Color(hex: 0x8E98A3)
    static let kiwi = Color(hex: 0x7FCB2A)
    /// The green under a white label (a selected segment): `kiwi` is too light for white text to read on it.
    static let kiwiDeep = Color(hex: 0x3E7C10)
    static let led = Color(hex: 0x8FD14F)
    static let signal = Color(hex: 0xFF6B5E)
    static let pending = Color(hex: 0x6CB4FF)
    static let idle = Color(hex: 0x5A636D)

    /// The LED color of a mod's state.
    static func color(_ state: ModStatus.State) -> Color {
        switch state {
        case .on: return led
        case .off: return idle
        case .needsRestart: return pending
        case .refused, .failed: return signal
        }
    }

    /// A mod's state in the window's words.
    static func words(_ state: ModStatus.State, reason: String) -> String {
        switch state {
        case .on: return "On"
        case .off: return "Off"
        case .needsRestart: return "Needs restart"
        case .failed: return "Failed"
        case .refused: return reason.hasPrefix("made for FL") ? "Not for your FL build" : "Refused"
        }
    }
}

extension Color {
    /// An sRGB color from 0xRRGGBB.
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// A mixer-style LED: a lit dot with a soft glow when on.
struct LED: View {
    let color: Color
    var lit = true
    var body: some View {
        Circle()
            .fill(lit ? color : color.opacity(0.35))
            .frame(width: 8, height: 8)
            .shadow(color: lit ? color.opacity(0.8) : .clear, radius: 3)
            .accessibilityHidden(true)
    }
}

/// The screen's title and one line saying what the screen is for.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 24, weight: .semibold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 14)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// The big green pad: the app's play button, the one bold thing in it.
struct LaunchPadStyle: ButtonStyle {
    /// The sidebar's smaller pad.
    var compact = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 16, weight: .semibold))
            .foregroundStyle(enabled ? Color.black.opacity(0.85) : Theme.secondary)
            .padding(.horizontal, compact ? 12 : 22)
            .frame(maxWidth: compact ? .infinity : nil, minHeight: compact ? 34 : 54)
            .background(
                RoundedRectangle(cornerRadius: compact ? 8 : 11, style: .continuous)
                    .fill(enabled ? Theme.kiwi.opacity(configuration.isPressed ? 0.8 : 1) : Theme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 8 : 11, style: .continuous)
                    .strokeBorder(enabled ? Color.white.opacity(0.25) : Theme.line, lineWidth: 1)
            )
            .shadow(color: enabled ? Theme.kiwi.opacity(0.35) : .clear, radius: compact ? 6 : 14, y: 2)
            .contentShape(Rectangle())
    }
}

/// The window's words are English, so its dates are too (24-hour clock).
let uiLocale = Locale(identifier: "en_GB")

/// An ISO 8601 date as "2 hours ago"; nil when it doesn't parse.
func relative(_ iso: String?) -> String? {
    guard let iso, let date = ISO8601DateFormatter().date(from: iso) else { return nil }
    let f = RelativeDateTimeFormatter()
    f.locale = uiLocale
    return f.localizedString(for: date, relativeTo: Date())
}
