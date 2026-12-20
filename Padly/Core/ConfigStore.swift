import Foundation
import Observation

@MainActor
@Observable
final class ConfigStore {
    private(set) var config: DeckConfig
    private(set) var lastError: String?
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored let directory: URL

    private var fileURL: URL { directory.appending(path: "config.json") }
    var backupDirectory: URL { directory.appending(path: "Backups") }

    static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Padly")
    }

    static var starterConfig: DeckConfig {
        DeckConfig(pages: [PageTemplate.media.page()], scripts: [])
    }

    init(directory: URL) {
        self.directory = directory
        self.config = Self.starterConfig
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        load()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            persist()
            return
        }
        do {
            config = try ConfigValidator.decode(Data(contentsOf: fileURL))
        } catch {
            let damaged = directory.appending(path: "config-defekt-\(Self.timestamp()).json")
            try? FileManager.default.moveItem(at: fileURL, to: damaged)
            lastError = "Die Konfiguration war beschädigt und wurde als \(damaged.lastPathComponent) gesichert."
            persist()
        }
    }

    func apply(_ change: (inout DeckConfig) throws -> Void) throws {
        var next = config
        try change(&next)
        guard next != config else { return }
        try ConfigValidator.validate(next)
        config = next
        persist()
        onChange()
    }

    func exportData() throws -> Data {
        try Self.encoder.encode(config)
    }

    @discardableResult
    func backup() throws -> URL {
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let url = backupDirectory.appending(path: "config-\(Self.timestamp())-\(UUID().uuidString.prefix(4)).json")
        try exportData().write(to: url, options: .atomic)
        return url
    }

    func importData(_ data: Data) throws {
        let imported = try ConfigValidator.decode(data)
        try backup()
        config = imported
        persist()
        onChange()
    }

    private func persist() {
        do {
            try Self.encoder.encode(config).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            lastError = "Speichern fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: Date())
    }
}
