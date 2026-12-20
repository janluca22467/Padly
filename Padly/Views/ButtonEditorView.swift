import SwiftUI
import UniformTypeIdentifiers

struct ButtonEditorView: View {
    let model: AppModel
    let buttonID: UUID
    @State private var choosingImage = false

    private var button: DeckButton {
        model.store.config.button(buttonID) ?? DeckButton(slot: 0, title: "", symbol: "", color: .slate, action: .none)
    }

    var body: some View {
        Form {
            TextField("Titel", text: binding(\.title) { String($0.prefix(ConfigValidator.maximumTitleLength)) })
            TextField("Statustext", text: Binding(get: { button.statusText ?? "" }, set: { value in
                let text = String(value.prefix(ConfigValidator.maximumTitleLength))
                update { $0.statusText = text.isEmpty ? nil : text }
            }), prompt: Text(DeckService.defaultStatus))
            .help("Erscheint kurz auf der Taste, wenn die Aktion geklappt hat.")
            if model.store.config.showStatus != true {
                Text("Statustexte sind aus. Einschalten in der Menüleiste unter „Status anzeigen“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Picker("Farbe", selection: binding(\.color)) {
                ForEach(ButtonColor.presets, id: \.color) { preset in
                    Text(preset.title).tag(preset.color)
                }
                if !button.color.isPreset {
                    Text("Eigene").tag(button.color)
                }
            }
            ColorPicker("Eigene Farbe", selection: customColor, supportsOpacity: false)
            Picker("Symbol", selection: binding(\.symbol)) {
                ForEach(symbols, id: \.self) { name in
                    Label {
                        Text(IconSet.title(name))
                    } icon: {
                        Image(nsImage: IconSet.image(name, side: 16))
                    }
                    .tag(name)
                }
            }
            LabeledContent("Eigenes Bild") {
                HStack {
                    Button("Wählen…") { choosingImage = true }
                    if button.imageData != nil {
                        Button("Entfernen") { update { $0.imageData = nil } }
                    }
                }
            }
            Section("Aktion") {
                ActionEditorView(model: model, action: binding(\.action), allowsSequence: true)
            }
            if button.action.needsAccessibility && !model.hasAccessibility {
                Text("Diese Aktion braucht die Berechtigung „Bedienungshilfen“.")
                    .foregroundStyle(Color.warning)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.png, .jpeg, .heic, .tiff]) { result in
            importImage(result)
        }
    }

    private var symbols: [String] {
        IconSet.names.contains(button.symbol) ? IconSet.names : IconSet.names + [button.symbol]
    }

    private var customColor: Binding<Color> {
        Binding(get: { Color(hex: button.color.hex) }, set: { value in
            guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
            let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { UInt32(max(0, min(1, $0)) * 255 + 0.5) }
            let next = ButtonColor(custom: parts[0] << 16 | parts[1] << 8 | parts[2])
            if next.hex != button.color.hex { update { $0.color = next } }
        })
    }

    private func update(_ change: (inout DeckButton) -> Void) {
        model.edit { try $0.updateButton(buttonID, change) }
    }

    private func binding<Value>(_ path: WritableKeyPath<DeckButton, Value>, transform: @escaping (Value) -> Value = { $0 }) -> Binding<Value> {
        Binding(get: { button[keyPath: path] }, set: { value in update { $0[keyPath: path] = transform(value) } })
    }

    private func importImage(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let image = NSImage(contentsOf: url), let data = PNGEncoder.encode(image, side: 160) else {
            model.notice = "Das Bild konnte nicht gelesen werden."
            return
        }
        update { $0.imageData = data }
    }
}
