import SwiftUI
import UniformTypeIdentifiers

struct SchemaForm: View {
    let fields: [PluginField]
    let values: [String: JSONValue]
    var dynamicOptions: [String: [PluginField.Option]] = [:]
    let onChange: (String, JSONValue) -> Void
    @State private var fileKey: String?

    var body: some View {
        ForEach(fields) { field in
            row(field)
        }
        .fileImporter(isPresented: Binding(get: { fileKey != nil }, set: { if !$0 { fileKey = nil } }), allowedContentTypes: [.item]) { result in
            if case .success(let url) = result, let key = fileKey {
                onChange(key, .string(url.path(percentEncoded: false)))
            }
            fileKey = nil
        }
    }

    private func value(_ field: PluginField) -> JSONValue {
        values[field.key] ?? field.fallback
    }

    private func choices(_ field: PluginField) -> [PluginField.Option] {
        guard field.isDynamic else { return field.options ?? [] }
        var list = dynamicOptions[field.key] ?? []
        let chosen = value(field).string ?? ""
        // Die gespeicherte Wahl bleibt sichtbar, auch wenn das Plugin sie gerade nicht anbietet.
        if !chosen.isEmpty && !list.contains(where: { $0.value == chosen }) { list.insert(.init(value: chosen, title: chosen), at: 0) }
        return [.init(value: "", title: list.isEmpty ? "Noch keine Einträge" : "Wählen…")] + list
    }

    @ViewBuilder
    private func row(_ field: PluginField) -> some View {
        switch field.type {
        case .text:
            CommittingField(title: field.title, value: value(field).string ?? "", secret: field.isSecret) { onChange(field.key, .string($0)) }
        case .number:
            CommittingField(title: field.title, value: (value(field).number ?? 0).formatted(.number.grouping(.never)), secret: false) { text in
                if let number = Double(text.replacingOccurrences(of: ",", with: ".")) { onChange(field.key, .number(number)) }
            }
        case .toggle:
            Toggle(field.title, isOn: Binding(get: { value(field).bool ?? false }, set: { onChange(field.key, .bool($0)) }))
        case .choice:
            Picker(field.title, selection: Binding(get: { value(field).string ?? "" }, set: { onChange(field.key, .string($0)) })) {
                ForEach(choices(field), id: \.value) { Text($0.title).tag($0.value) }
            }
        case .file:
            LabeledContent(field.title) {
                HStack {
                    Text(value(field).string.flatMap { $0.isEmpty ? nil : $0 } ?? "Keine Datei").lineLimit(1).truncationMode(.middle)
                    Button("Wählen…") { fileKey = field.key }
                }
            }
        }
    }
}

private struct CommittingField: View {
    let title: String
    let value: String
    let secret: Bool
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if secret {
                SecureField(title, text: $draft)
            } else {
                TextField(title, text: $draft)
            }
        }
        .focused($focused)
        .onAppear { draft = value }
        .onChange(of: value) { draft = value }
        .onChange(of: focused) { if !focused { save() } }
        .onSubmit(save)
        .onDisappear(perform: save)
    }

    private func save() {
        if draft != value { commit(draft) }
    }
}

struct PluginActionPicker: View {
    let model: AppModel
    @Binding var action: ButtonAction
    let onCommit: () -> Void

    private var choices: [(reference: PluginReference, title: String)] {
        model.plugins.plugins.compactMap(\.manifest).flatMap { manifest in
            manifest.actions.map { (PluginReference(pluginID: manifest.id, actionID: $0.id, parameters: [:]), "\(manifest.name): \($0.title)") }
        }
    }

    private var current: PluginReference? {
        if case .plugin(let reference) = action { reference } else { nil }
    }

    var body: some View {
        if choices.isEmpty {
            Text("Installiere zuerst im Reiter „Plugins“ ein Plugin.").foregroundStyle(.secondary)
        } else {
            Picker("Plugin-Aktion", selection: Binding(get: { current.map { "\($0.pluginID)/\($0.actionID)" } ?? "" }, set: select)) {
                Text("Wählen…").tag("")
                ForEach(choices, id: \.title) { Text($0.title).tag("\($0.reference.pluginID)/\($0.reference.actionID)") }
            }
            if let reference = current, let fields = model.plugins.plugin(reference.pluginID)?.manifest?.action(reference.actionID)?.parameters {
                SchemaForm(fields: fields, values: reference.parameters, dynamicOptions: model.plugins.options[reference.pluginID] ?? [:]) { key, value in
                    var next = reference
                    next.parameters[key] = value
                    action = .plugin(next)
                }
                .id("\(reference.pluginID)/\(reference.actionID)")
            }
        }
    }

    private func select(_ identifier: String) {
        guard let choice = choices.first(where: { "\($0.reference.pluginID)/\($0.reference.actionID)" == identifier }) else { return }
        onCommit()
        action = .plugin(choice.reference)
    }
}
