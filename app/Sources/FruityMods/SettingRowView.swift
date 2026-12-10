// One settings row, drawn from its declaration in mod.json or platform.json.
import AppKit
import FruityModsKit
import SwiftUI

/// One settings row from a manifest, the same rows FL's `Mods > Settings…` window draws.
struct SettingRowView: View {
    @EnvironmentObject var model: AppModel
    let row: SettingRow

    var body: some View {
        switch row.type {
        case "section":
            Text(row.title ?? row.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary).padding(.top, 4)
        case "bool":
            Toggle(isOn: Binding(get: { model.value(row)?.bool ?? false }, set: { model.set(row.key!, .bool($0)) })) { label }
                .toggleStyle(.switch).tint(Theme.kiwi)
        case "choice":
            Picker(selection: Binding(get: { model.value(row)?.text ?? "" }, set: { choose($0) })) {
                ForEach(row.options ?? [], id: \.self) { option in Text(option.count > 1 ? option[1] : option[0]).tag(option[0]) }
            } label: { label }
        case "color":
            ColorPicker(selection: Binding(get: { Color(hexString: model.value(row)?.string ?? "#000000") },
                                           set: { model.set(row.key!, .string($0.hexString)) }), supportsOpacity: false) { label }
        case "text", "shortcut":
            LabeledContent { TextRowField(row: row) } label: { label }
        case "action":
            LabeledContent {
                Button(row.title ?? row.label) {}.disabled(true)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label)
                    Text("Runs inside FL Studio: Mods > Settings…").font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            }
        default:
            EmptyView()
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label)
            if let help = row.help, !help.isEmpty {
                Text(help).font(.system(size: 11)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A choice keeps the JSON type of its default: a number stays a number.
    private func choose(_ value: String) {
        if case .number = row.default, let n = Double(value) { model.set(row.key!, .number(n)) } else { model.set(row.key!, .string(value)) }
    }
}

/// A text value saved when editing ends (Return or leaving the field), not on every key.
private struct TextRowField: View {
    @EnvironmentObject var model: AppModel
    let row: SettingRow
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(row.type == "shortcut" ? "ctrl+b" : "", text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: row.type == "shortcut" ? 140 : 260)
            .focused($focused)
            .onAppear { text = model.value(row)?.string ?? "" }
            .onSubmit(save)
            .onChange(of: focused) { if !$0 { save() } }
    }

    private func save() {
        if text != (model.value(row)?.string ?? "") { model.set(row.key!, .string(text)) }
    }
}

extension Color {
    /// A color from "#RRGGBB".
    init(hexString: String) {
        let hex = UInt32(hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(hex: hex)
    }

    /// The color as "#RRGGBB" in sRGB, as settings.json keeps colors.
    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}
