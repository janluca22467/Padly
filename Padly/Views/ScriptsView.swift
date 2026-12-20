import SwiftUI
import UniformTypeIdentifiers

struct ScriptsView: View {
    let model: AppModel
    @State private var selection: UUID?
    @State private var choosingFile = false
    @State private var scriptToDelete: Script?

    private var scripts: [Script] { model.store.config.scripts }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                List(scripts, selection: $selection) { Text($0.name).tag($0.id) }
                Button("Skript hinzufügen…") { choosingFile = true }
            }
            .padding(8)
            .frame(width: 240)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            let script = Script(name: url.deletingPathExtension().lastPathComponent, path: url.path(percentEncoded: false), arguments: [], timeoutSeconds: 30)
            model.edit { $0.scripts.append(script) }
            selection = script.id
        }
        .confirmationDialog("Skript „\(scriptToDelete?.name ?? "")“ aus Padly entfernen?", isPresented: Binding(get: { scriptToDelete != nil }, set: { if !$0 { scriptToDelete = nil } }), presenting: scriptToDelete) { script in
            Button("Entfernen", role: .destructive) {
                model.edit { $0.scripts.removeAll { $0.id == script.id } }
                selection = nil
            }
        } message: { _ in
            Text("Die Datei selbst bleibt erhalten.")
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let script = scripts.first(where: { $0.id == selection }) {
            Form {
                TextField("Name", text: binding(script, \.name))
                LabeledContent("Datei") { Text(script.path).textSelection(.enabled) }
                Section("Argumente, eines je Zeile") {
                    TextEditor(text: Binding(
                        get: { script.arguments.joined(separator: "\n") },
                        set: { binding(script, \.arguments).wrappedValue = $0.isEmpty ? [] : $0.components(separatedBy: "\n") }
                    ))
                    .font(.body.monospaced())
                    .frame(height: 100)
                }
                TextField("Zeitlimit in Sekunden", value: binding(script, \.timeoutSeconds), format: .number)
                if let notice = model.notice {
                    Text(notice).foregroundStyle(Color.warning)
                }
                Button("Entfernen…", role: .destructive) { scriptToDelete = script }
            }
            .formStyle(.grouped)
            .id(script.id)
        } else {
            Text(scripts.isEmpty ? "Noch keine Skripte. Nur hier gewählte Dateien können von Tasten ausgeführt werden." : "Wähle links ein Skript.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(32)
        }
    }

    private func binding<Value>(_ script: Script, _ path: WritableKeyPath<Script, Value>) -> Binding<Value> {
        Binding(get: { scripts.first { $0.id == script.id }?[keyPath: path] ?? script[keyPath: path] }, set: { value in
            model.edit { config in
                if let index = config.scripts.firstIndex(where: { $0.id == script.id }) {
                    config.scripts[index][keyPath: path] = value
                }
            }
        })
    }
}
