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
