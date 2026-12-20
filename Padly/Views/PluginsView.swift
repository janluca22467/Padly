import SwiftUI
import UniformTypeIdentifiers

struct PluginsView: View {
    let model: AppModel
    @State private var selection: String?
    @State private var choosing = false
    @State private var browsing = false
    @State private var candidate: Candidate?
    @State private var pluginToRemove: String?
    @State private var message: String?

    struct Candidate: Identifiable {
        let package: PluginPackage
        let url: URL
        let downloaded: Bool
        var id: String { package.digest }
    }

    private var manager: PluginManager { model.plugins }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                List(manager.plugins, selection: $selection) { plugin in
                    Text(plugin.manifest?.name ?? plugin.id).tag(plugin.id)
                }
                ForEach(model.updates.offers) { offer in
                    Button("\(offer.package.manifest.name) \(offer.entry.version) prüfen…") {
                        candidate = Candidate(package: offer.package, url: offer.url, downloaded: true)
                    }
                }
                Button("Bibliothek…") { browsing = true }
                Button("Plugin importieren…") { choosing = true }
                if let message = message ?? manager.lastError { Text(message).foregroundStyle(Color.warning).font(.callout) }
            }
            .padding(8)
            .frame(width: 240)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "padplug") ?? .zip]) { result in
            if case .success(let url) = result { inspect(url) }
        }
        .onAppear(perform: openPending)
        .sheet(isPresented: $browsing) {
            LibraryView(manager: manager) { package, url in
                browsing = false
                Task { candidate = Candidate(package: package, url: url, downloaded: true) }
            } close: {
                browsing = false
            }
        }
        .onChange(of: model.pendingPluginURL) { openPending() }
        .sheet(item: $candidate) { PluginApprovalView(candidate: $0, existing: manager.plugin($0.package.manifest.id)?.manifest?.version, approve: install) { candidate = nil } }
        .confirmationDialog("Plugin samt Einstellungen und Geheimnissen entfernen?", isPresented: Binding(get: { pluginToRemove != nil }, set: { if !$0 { pluginToRemove = nil } }), presenting: pluginToRemove) { id in
            Button("Entfernen", role: .destructive) {
                manager.uninstall(id)
                selection = nil
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let plugin = manager.plugins.first(where: { $0.id == selection }) {
            Form {
                Section(plugin.manifest.map { "\($0.name) \($0.version)" } ?? plugin.id) {
                    if let text = plugin.manifest?.description { Text(text) }
                    LabeledContent("ID", value: plugin.id)
                    LabeledContent("Status", value: status(plugin))
                    LabeledContent("Rechte", value: plugin.record.permissions.isEmpty ? "Keine" : plugin.record.permissions.map(\.rawValue).joined(separator: ", "))
                    Toggle("Eingeschaltet", isOn: Binding(get: { plugin.record.enabled }, set: { manager.setEnabled(plugin.id, $0) }))
                        .disabled(plugin.package == nil)
                    HStack {
                        Button("Neu starten") { manager.restart(plugin.id) }
                            .disabled(!plugin.record.enabled || plugin.package == nil)
                        Button("Entfernen…", role: .destructive) { pluginToRemove = plugin.id }
                    }
                }
                if let manifest = plugin.manifest {
                    Section("Aktionen") {
                        ForEach(manifest.actions) { action in
                            Label {
                                Text(action.title)
                            } icon: {
                                if let data = manager.iconData(pluginID: manifest.id, actionID: action.id), let image = NSImage(data: data) {
                                    Image(nsImage: image).resizable().scaledToFit().frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: action.symbol)
                                }
                            }
                        }
                    }
                }
                if let fields = plugin.manifest?.settings, !fields.isEmpty {
                    Section("Einstellungen") {
                        SchemaForm(fields: fields, values: manager.settings(plugin.id), dynamicOptions: manager.options[plugin.id] ?? [:]) { key, value in
                            do {
                                try manager.updateSettings(plugin.id, [key: value])
                                message = nil
                            } catch {
                                message = error.localizedDescription
                            }
                        }
                        if plugin.manifest?.hasHostSetting == true {
                            Text("Mit einer eingetragenen Adresse erlaubst du dem Plugin, sie anzusprechen. Möglich sind Servernamen und private IPv4-Adressen.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let lines = manager.logs[plugin.id], !lines.isEmpty {
                    Section("Protokoll") {
                        Text(lines.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            .id(plugin.id)
        } else {
            Text(manager.plugins.isEmpty ? "Noch keine Plugins. Importiere eine .padplug-Datei." : "Wähle links ein Plugin.")
                .foregroundStyle(.secondary)
        }
    }

    private func status(_ plugin: InstalledPlugin) -> String {
        if let problem = plugin.problem { return problem }
        if !plugin.record.enabled { return "Ausgeschaltet" }
        return switch manager.statuses[plugin.id] ?? .stopped {
        case .stopped: "Angehalten"
        case .starting: "Startet"
        case .running: "Läuft"
        case .restarting: "Wird neu gestartet"
        case .failed(let reason): reason
        }
    }

    private func openPending() {
        guard let url = model.pendingPluginURL else { return }
        model.pendingPluginURL = nil
        inspect(url)
    }

    private func inspect(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            candidate = Candidate(package: try PluginPackage.open(url, appVersion: manager.appVersion), url: url, downloaded: PluginPackage.isDownloaded(url))
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    private func install(_ approved: Candidate) {
        do {
            try manager.install(approved.package)
            model.updates.dismissOffer(approved.package.manifest.id)
            selection = approved.package.manifest.id
        } catch {
            message = error.localizedDescription
        }
        candidate = nil
    }
}

struct PluginApprovalView: View {
    let candidate: PluginsView.Candidate
    let existing: String?
    let approve: (PluginsView.Candidate) -> Void
    let cancel: () -> Void

    private var manifest: PluginManifest { candidate.package.manifest }

    private var blocked: Bool { candidate.downloaded && candidate.package.signature != .trusted }

    private var trust: String {
        switch candidate.package.signature {
        case .trusted:
            "Signiert mit dem Schlüssel der Padly-Bibliothek."
        case .unknown(let fingerprint):
            "Signiert mit einem unbekannten Schlüssel (\(fingerprint))." + (blocked ? " Geladene Plugins mit unbekanntem Schlüssel werden nicht installiert." : "")
        case .unsigned:
            blocked
                ? "Diese Datei wurde aus dem Internet geladen und ist nicht signiert. Sie wird nicht installiert."
                : "Lokales Paket ohne Signatur. Geprüft ist nur, dass der Inhalt zu den Prüfsummen passt."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("„\(manifest.name)“ \(manifest.version) installieren?").font(.title2.weight(.semibold))
            if let existing { Text("Ersetzt die installierte Version \(existing).") }
            Grid(alignment: .leading, verticalSpacing: 4) {
                GridRow { Text("ID").foregroundStyle(.secondary); Text(manifest.id) }
                GridRow { Text("Autor laut Paket").foregroundStyle(.secondary); Text(manifest.author ?? "Nicht angegeben") }
                GridRow { Text("Herkunft laut Paket").foregroundStyle(.secondary); Text(manifest.origin ?? "Nicht angegeben") }
                GridRow { Text("Quelle").foregroundStyle(.secondary); Text(candidate.url.isFileURL ? candidate.url.path(percentEncoded: false) : candidate.url.absoluteString).lineLimit(2).truncationMode(.middle) }
            }
            Divider()
            Text("Verlangte Rechte").font(.headline)
            if manifest.permissions.isEmpty { Text("Keine") }
            ForEach(manifest.permissions, id: \.self) { Text("• " + $0.title) }
            if let hosts = manifest.networkHosts, !hosts.isEmpty {
                Text("Server: " + hosts.joined(separator: ", "))
            }
            if manifest.hasHostSetting {
                Text("Dazu kommen Adressen, die du später in den Einstellungen einträgst.")
            }
            Divider()
            Text(trust)
                .foregroundStyle(blocked || candidate.downloaded && candidate.package.signature != .trusted ? Color.warning : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Installieren") { approve(candidate) }
                    .disabled(blocked)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
