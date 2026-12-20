import SwiftUI
import UniformTypeIdentifiers

struct GeneralView: View {
    @Bindable var model: AppModel
    @State private var importing = false
    @State private var exporting = false
    @State private var pendingImport: PendingImport?
    @State private var message: String?

    private struct PendingImport {
        let data: Data
        let summary: String
    }

    var body: some View {
        Form {
            Section("Server") {
                TextField("Port", value: $model.port, format: .number.grouping(.never))
                    .onSubmit(applyPort)
                Button("Server neu starten", action: applyPort)
                if case .failed(let reason) = model.serverStatus {
                    Text(reason).foregroundStyle(Color.warning)
                }
            }
            Section("Im Browser") {
                Toggle("Seiten oben als Reiter", isOn: Binding(get: { model.store.config.showTabs ?? true }, set: { value in
                    model.edit { $0.showTabs = value }
                }))
                Text(model.store.config.showTabs ?? true
                     ? "Die Seiten stehen oben in einer Leiste."
                     : "Die Leiste oben ist aus, die Tasten werden größer. Lege Tasten mit der Aktion „Seite wechseln“ an, um zwischen Seiten zu springen. Wischen geht weiterhin.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Klickgeräusch im Browser") {
                Toggle("Beim Drücken abspielen", isOn: sound(\.enabled))
                Picker("Klang", selection: sound(\.sound)) {
                    ForEach(ClickSound.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!(model.store.config.sound?.enabled ?? false))
                LabeledContent("Lautstärke") {
                    HStack {
                        Slider(value: sound(\.volume), in: 0.05...1)
                        Text("\(Int(((model.store.config.sound?.volume ?? SoundSettings().volume) * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .disabled(!(model.store.config.sound?.enabled ?? false))
                Text("Das Handy spielt den Klang ab. Steht es auf lautlos, bleibt es meist still.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Berechtigungen") {
                LabeledContent("Bedienungshilfen", value: model.hasAccessibility ? "Erteilt" : "Fehlt")
                if !model.hasAccessibility {
                    Button("Berechtigung erteilen") { model.requestAccessibility() }
                }
            }
            Section("Updates") {
                LabeledContent("Padly", value: "Version \(model.updates.appVersion)")
                if let date = model.updates.lastChecked {
                    LabeledContent("Zuletzt geprüft", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                ForEach(model.updates.report, id: \.self) { Text($0) }
                if let error = model.updates.appError { Text(error).foregroundStyle(Color.warning) }
                HStack {
                    Button(model.updates.checking ? "Prüft…" : "Jetzt prüfen") {
                        Task { await model.updates.check(manual: true) }
                    }
                    .disabled(model.updates.checking || model.updates.installing)
                    if let release = model.updates.appRelease {
                        Button("Auf \(release.version) aktualisieren…") {
                            Task { await model.updates.offer(release) }
                        }
                        .disabled(model.updates.installing)
                    }
                    Button("Update-Sicherungen zeigen") {
                        try? FileManager.default.createDirectory(at: model.updates.backups, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(model.updates.backups)
                    }
                }
            }
            Section("Konfiguration") {
                HStack {
                    Button("Exportieren…") { exporting = true }
                    Button("Importieren…") { importing = true }
                    Button("Sicherungen zeigen") {
                        try? FileManager.default.createDirectory(at: model.store.backupDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(model.store.backupDirectory)
                    }
                }
                if let message { Text(message) }
                if let error = model.store.lastError { Text(error).foregroundStyle(Color.warning) }
            }
        }
        .formStyle(.grouped)
        .fileExporter(isPresented: $exporting, document: ConfigDocument(data: (try? model.store.exportData()) ?? Data()), contentType: .json, defaultFilename: "Padly-Konfiguration") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], onCompletion: prepareImport)
        .alert("Konfiguration ersetzen?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }), presenting: pendingImport) { pending in
            Button("Ersetzen", role: .destructive) { apply(pending) }
            Button("Abbrechen", role: .cancel) {}
        } message: { pending in
            Text(pending.summary)
        }
    }

    private func applyPort() {
        guard (1024...65535).contains(model.port) else {
            model.port = AppModel.defaultPort
            return
        }
        model.restartServer()
    }

    private func prepareImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let config = try ConfigValidator.decode(data)
            var summary = "\(config.pages.count) Seiten. Vorher wird eine Sicherung angelegt."
            if !config.scripts.isEmpty {
                let list = config.scripts.map { ([$0.path] + $0.arguments).joined(separator: " ") }.joined(separator: "\n")
                summary += "\n\nDie Datei kann folgende Programme ausführen. Importiere sie nur, wenn du der Quelle vertraust:\n\(list)"
            }
            pendingImport = PendingImport(data: data, summary: summary)
        } catch {
            message = error.localizedDescription
        }
    }

    private func apply(_ pending: PendingImport) {
        do {
            try model.store.importData(pending.data)
            message = "Import abgeschlossen."
        } catch {
            message = error.localizedDescription
        }
    }

    private func sound<Value>(_ path: WritableKeyPath<SoundSettings, Value>) -> Binding<Value> {
        Binding(get: { (model.store.config.sound ?? SoundSettings())[keyPath: path] }, set: { value in
            model.edit { config in
                var settings = config.sound ?? SoundSettings()
                settings[keyPath: path] = value
                config.sound = settings
            }
        })
    }
}

struct ConfigDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
