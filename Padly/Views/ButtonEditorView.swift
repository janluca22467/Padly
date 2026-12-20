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
            Picker("Farbe", selection: binding(\.color)) {
                ForEach(ButtonColor.allCases, id: \.self) { color in
                    Text(color.title).tag(color)
                }
            }
            Picker("Symbol", selection: binding(\.symbol)) {
                ForEach(symbols, id: \.self) { name in
                    Label(name, systemImage: name).tag(name)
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
        SymbolCatalog.names.contains(button.symbol) ? SymbolCatalog.names : SymbolCatalog.names + [button.symbol]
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
