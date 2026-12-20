import SwiftUI

struct LibraryView: View {
    let manager: PluginManager
    let choose: (PluginPackage, URL) -> Void
    let close: () -> Void
    @State private var entries: [LibraryEntry]?
    @State private var message: String?
    @State private var loading: String?
    @State private var images: [String: NSImage] = [:]
    private let library = PluginLibrary()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plugin-Bibliothek").font(.title2.weight(.semibold))
            if let entries {
                if entries.isEmpty {
                    Text("Die Bibliothek ist noch leer.").foregroundStyle(.secondary)
                }
                List(entries) { entry in
                    HStack(spacing: 12) {
                        picture(entry)
                        VStack(alignment: .leading) {
                            Text("\(entry.name) \(entry.version)")
                            Text(entry.description).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(action(for: entry)) { load(entry) }
                            .disabled(loading != nil || !isNewer(entry))
                    }
                }
            } else if message == nil {
                ProgressView("Verzeichnis wird geladen")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let message { Text(message).foregroundStyle(Color.warning) }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Schließen", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 420)
        .task {
            do {
                let found = try await library.entries()
                entries = found
                for entry in found {
                    if let data = await library.image(for: entry) { images[entry.id] = NSImage(data: data) }
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func picture(_ entry: LibraryEntry) -> some View {
        Group {
            if let image = images[entry.id] {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            }
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }

    private func installed(_ entry: LibraryEntry) -> String? {
        manager.plugin(entry.id)?.manifest?.version
    }

    private func isNewer(_ entry: LibraryEntry) -> Bool {
        installed(entry).map { ManifestValidator.isNewer(entry.version, than: $0) } ?? true
    }

    private func action(for entry: LibraryEntry) -> String {
        if loading == entry.id { return "Lädt…" }
        if installed(entry) == nil { return "Installieren…" }
        return isNewer(entry) ? "Aktualisieren…" : "Installiert"
    }

    private func load(_ entry: LibraryEntry) {
        loading = entry.id
        message = nil
        Task {
            do {
                let package = try await library.package(for: entry, appVersion: manager.appVersion)
                choose(package, library.base.appending(path: entry.package))
            } catch {
                message = error.localizedDescription
            }
            loading = nil
        }
    }
}
