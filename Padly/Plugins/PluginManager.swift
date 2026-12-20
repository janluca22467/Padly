import Foundation
import Observation

struct PluginRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var digest: String
    var permissions: [PluginPermission]
    var enabled: Bool
}

struct LiveState: Encodable, Equatable, Sendable {
    var title: String?
    var symbol: String?
    var subtitle: String?
    var cover: String?
    var progress: LiveProgress?
}

struct LiveProgress: Codable, Equatable, Sendable {
    var position: Double
    var duration: Double
    var playing: Bool
    var stamp: Date

    func now(_ date: Date = Date()) -> LiveProgress {
        guard playing else { return self }
        return LiveProgress(position: min(duration, position + max(0, date.timeIntervalSince(stamp))), duration: duration, playing: playing, stamp: date)
    }

    static func parse(_ value: JSONValue) -> LiveProgress? {
        guard let duration = value["duration"].number, duration.isFinite, duration > 0, duration < 86_400,
              let position = value["position"].number, position.isFinite else { return nil }
        return LiveProgress(position: min(max(position, 0), duration), duration: duration, playing: value["playing"].bool ?? false, stamp: Date())
    }
}

struct InstalledPlugin: Identifiable {
    var record: PluginRecord
    var package: PluginPackage?
    var problem: String?

    var id: String { record.id }
    var manifest: PluginManifest? { package?.manifest }
}

@MainActor
@Observable
final class PluginManager {
    private(set) var plugins: [InstalledPlugin] = []
    private(set) var statuses: [String: PluginProcess.Status] = [:]
    private(set) var states: [String: [String: LiveState]] = [:]
    private(set) var logs: [String: [String]] = [:]
    private(set) var options: [String: [String: [PluginField.Option]]] = [:]
    var lastError: String?

    @ObservationIgnored var onStructureChange: () -> Void = {}
    @ObservationIgnored var onStateChange: () -> Void = {}
    @ObservationIgnored private var processes: [String: PluginProcess] = [:]
    @ObservationIgnored private var callTimes: [String: [Date]] = [:]
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let executable: URL
    @ObservationIgnored private let secrets: (String) -> SecretStorage
    @ObservationIgnored private let system: PluginSystemAccess
    @ObservationIgnored private let timing: PluginProcess.Timing
    let appVersion: String
    @ObservationIgnored private let trustedKeys: Set<String>

    private var indexURL: URL { directory.appending(path: "plugins.json") }

    init(directory: URL, executable: URL, appVersion: String, system: PluginSystemAccess, secrets: @escaping (String) -> SecretStorage, timing: PluginProcess.Timing = .init(), trustedKeys: Set<String> = PluginTrust.trustedKeys) {
        self.trustedKeys = trustedKeys
        self.directory = directory
        self.executable = executable
        self.appVersion = appVersion
        self.system = system
        self.secrets = secrets
        self.timing = timing
        try? FileManager.default.createDirectory(at: directory.appending(path: "Plugins"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: directory.appending(path: "PluginData"), withIntermediateDirectories: true)
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let records = try? JSONDecoder().decode([PluginRecord].self, from: data) else { return }
        plugins = records.filter { ManifestValidator.isValidPluginID($0.id) }.map { record in
            do {
                let package = try readInstalled(record.id)
                guard package.digest == record.digest else { throw PluginError("Die installierten Dateien wurden verändert.") }
                return InstalledPlugin(record: record, package: package)
            } catch {
                return InstalledPlugin(record: record, problem: error.localizedDescription)
            }
        }
    }

    func startAll() {
        plugins.filter { $0.record.enabled }.forEach { start($0.id) }
    }

    func stopAll() {
        processes.values.forEach { $0.stop() }
    }

    func plugin(_ id: String) -> InstalledPlugin? {
        plugins.first { $0.id == id }
    }

    func process(_ id: String) -> PluginProcess? {
        processes[id]
    }

    @discardableResult
    func install(_ package: PluginPackage) throws -> URL? {
        let id = package.manifest.id
        let manager = FileManager.default
        let staging = directory.appending(path: "Plugins/.\(id).neu")
        try? manager.removeItem(at: staging)
        for (path, content) in package.files {
            let url = staging.appending(path: path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url)
        }
        let enabled = plugin(id)?.record.enabled ?? true
        processes.removeValue(forKey: id)?.stop()
        let backup = try backUp(id)
        do {
            try manager.moveItem(at: staging, to: folder(id))
        } catch {
            if let backup { try? manager.copyItem(at: backup.appending(path: "files"), to: folder(id)) }
            start(id)
            throw error
        }
        let record = PluginRecord(id: id, digest: package.digest, permissions: package.manifest.permissions, enabled: enabled)
        try activate(InstalledPlugin(record: record, package: package))
        return backup
    }

    func restore(_ id: String, from backup: URL) throws {
        let manager = FileManager.default
        let record = try JSONDecoder().decode(PluginRecord.self, from: Data(contentsOf: backup.appending(path: "record.json")))
        guard record.id == id else { throw PluginError("Die Sicherung gehört zu einem anderen Plugin.") }
        processes.removeValue(forKey: id)?.stop()
        _ = try backUp(id)
        try manager.copyItem(at: backup.appending(path: "files"), to: folder(id))
        let saved = backup.appending(path: "settings.json")
        if manager.fileExists(atPath: saved.path(percentEncoded: false)) {
            try Data(contentsOf: saved).write(to: settingsURL(id), options: .atomic)
        }
        try activate(InstalledPlugin(record: record, package: try readInstalled(id)))
    }

    var backupDirectory: URL { directory.appending(path: "Backups") }

    private func backUp(_ id: String) throws -> URL? {
        let manager = FileManager.default
        let current = folder(id)
        guard manager.fileExists(atPath: current.path(percentEncoded: false)) else { return nil }
        let version = plugin(id)?.manifest?.version ?? "unbekannt"
        let backup = backupDirectory.appending(path: "plugins/\(id)/\(version)-\(AppUpdater.stamp())")
        try manager.createDirectory(at: backup, withIntermediateDirectories: true)
        if let record = plugin(id)?.record {
            try JSONEncoder().encode(record).write(to: backup.appending(path: "record.json"))
        }
        if manager.fileExists(atPath: settingsURL(id).path(percentEncoded: false)) {
            try manager.copyItem(at: settingsURL(id), to: backup.appending(path: "settings.json"))
        }
        try manager.moveItem(at: current, to: backup.appending(path: "files"))
        return backup
    }

    private func activate(_ installed: InstalledPlugin) throws {
        let id = installed.id
        plugins.removeAll { $0.id == id }
        plugins.append(installed)
        try persist()
        states[id] = nil
        statuses[id] = nil
        start(id)
        onStructureChange()
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let index = plugins.firstIndex(where: { $0.id == id }) else { return }
        plugins[index].record.enabled = enabled
        save()
        if enabled {
            start(id)
        } else {
            processes[id]?.stop()
            states[id] = nil
        }
        onStructureChange()
    }

    func restart(_ id: String) {
        start(id)
    }

    func uninstall(_ id: String) {
        guard plugin(id) != nil else { return }
        processes.removeValue(forKey: id)?.stop()
        plugins.removeAll { $0.id == id }
        states[id] = nil
        statuses[id] = nil
        logs[id] = nil
        try? FileManager.default.removeItem(at: folder(id))
        try? FileManager.default.removeItem(at: settingsURL(id))
        try? secrets(id).write(Data("{}".utf8))
        save()
        onStructureChange()
    }

    func settings(_ id: String) -> [String: JSONValue] {
        let fields = plugin(id)?.manifest?.settings ?? []
        let plain = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: settingsURL(id)))) ?? [:]
        let hidden = secretValues(id)
        return Dictionary(uniqueKeysWithValues: fields.map { field in
            let stored = field.isSecret ? hidden[field.key] : plain[field.key]
            return (field.key, stored.flatMap { field.accepts($0) ? $0 : nil } ?? field.fallback)
        })
    }

    func updateSettings(_ id: String, _ changes: [String: JSONValue]) throws {
        guard let fields = plugin(id)?.manifest?.settings else { throw PluginError("Das Plugin hat keine Einstellungen.") }
        var plain = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: settingsURL(id)))) ?? [:]
        var hidden = secretValues(id)
        var secretsChanged = false
        for (key, value) in changes {
            guard let field = fields.first(where: { $0.key == key }), field.accepts(value) else {
                throw PluginError("Der Wert für „\(key)“ ist ungültig.")
            }
            if field.isSecret {
                hidden[key] = value
                secretsChanged = true
            } else {
                plain[key] = value
            }
        }
        if secretsChanged { try secrets(id).write(try JSONEncoder().encode(hidden)) }
        try JSONEncoder().encode(plain).write(to: settingsURL(id), options: .atomic)
        processes[id]?.notifySettings(.object(settings(id)))
        onStructureChange()
    }

    func blockReason(for reference: PluginReference) -> String? {
        guard let plugin = plugin(reference.pluginID), let manifest = plugin.manifest else { return "Das Plugin ist am Mac nicht installiert oder beschädigt." }
        guard plugin.record.enabled else { return "Das Plugin „\(manifest.name)“ ist ausgeschaltet." }
        guard let action = manifest.action(reference.actionID) else { return "Das Plugin kennt diese Aktion nicht mehr." }
        if case .failed(let reason) = statuses[reference.pluginID] { return reason }
        let needed = Set(action.permissions ?? [])
        if !needed.isSubset(of: plugin.record.permissions) { return "Dem Plugin fehlt eine Berechtigung." }
        if !needed.isDisjoint(with: [.keyboard, .media]) && !system.hasAccessibility { return DeckService.accessibilityHint }
        return nil
    }

    func invoke(_ reference: PluginReference) async throws {
        if let reason = blockReason(for: reference) { throw ActionFailure(reason: reason) }
        guard let action = plugin(reference.pluginID)?.manifest?.action(reference.actionID), let process = processes[reference.pluginID] else {
            throw ActionFailure(reason: "Das Plugin läuft nicht.")
        }
        let parameters = Dictionary(uniqueKeysWithValues: (action.parameters ?? []).map { field in
            (field.key, reference.parameters[field.key].flatMap { field.accepts($0) ? $0 : nil } ?? field.fallback)
        })
        let result = try await process.invoke(action: action.id, params: .object(parameters))
        if result["ok"].bool == false {
            throw ActionFailure(reason: result["message"].string ?? "Das Plugin meldet einen Fehler.")
        }
    }

    func liveState(for reference: PluginReference) -> LiveState? {
        let own = Self.stateKey(reference.actionID, reference.parameters)
        return states[reference.pluginID]?[own] ?? states[reference.pluginID]?[reference.actionID]
    }

    /// Ein Status kann für die ganze Aktion gelten oder nur für Tasten mit bestimmten Parametern.
    private static func stateKey(_ action: String, _ parameters: [String: JSONValue]) -> String {
        let parts = parameters.compactMap { key, value in value.string.map { "\(key)=\($0)" } }.sorted()
        return ([action] + parts).joined(separator: "\u{1}")
    }

    func iconData(pluginID: String, actionID: String) -> Data? {
        guard let package = plugin(pluginID)?.package, let path = package.manifest.action(actionID)?.icon else { return nil }
        return package.files[path]
    }

    private func start(_ id: String) {
        guard let plugin = plugin(id), plugin.record.enabled, let package = plugin.package,
              let code = package.files[package.manifest.main] else { return }
        processes[id]?.stop()
        let process = PluginProcess(executable: executable, timing: timing)
        let approved = Set(plugin.record.permissions)
        process.initializeParams = { [weak self] in
            .object([
                "code": .string(String(decoding: code, as: UTF8.self)),
                "permissions": .array(approved.map { .string($0.rawValue) }),
                "settings": .object(self?.settings(id) ?? [:])
            ])
        }
        process.onStatus = { [weak self] status in
            guard let self else { return }
            statuses[id] = status
            if status != .running {
                states[id] = nil
                options[id] = nil
            }
            onStructureChange()
        }
        process.onNotification = { [weak self] method, params in
            self?.receive(method, params, from: id)
        }
        process.onRequest = { [weak self, weak process] method, params in
            guard let self, let process else { throw PluginError("Das Plugin wurde beendet.") }
            try limit(id)
            let host = PluginHost(manifest: package.manifest, approved: approved, settings: { self.settings(id) }, system: system)
            return try await host.handle(method: method, params: params, userInitiated: process.activeInvocations > 0)
        }
        processes[id] = process
        process.start()
    }

    private func limit(_ id: String) throws {
        let now = Date()
        let recent = (callTimes[id] ?? []).filter { now.timeIntervalSince($0) < 10 }
        guard recent.count < PluginHost.callsPerWindow else { throw PluginError("Zu viele Aufrufe in kurzer Zeit.") }
        callTimes[id] = recent + [now]
    }

    private func receive(_ method: String, _ params: JSONValue, from id: String) {
        switch method {
        case "state.set":
            guard let action = params["action"].string, plugin(id)?.manifest?.action(action) != nil else { return }
            let next = LiveState(
                title: params["title"].string.map { String($0.prefix(ConfigValidator.maximumTitleLength)) },
                symbol: params["symbol"].string.flatMap { ConfigValidator.isValidSymbol($0) && !$0.isEmpty ? $0 : nil },
                subtitle: params["subtitle"].string.map { String($0.prefix(ConfigValidator.maximumTitleLength)) }.flatMap { $0.isEmpty ? nil : $0 },
                cover: params["image"].string.flatMap { ArtworkStore.isValidKey($0) && ArtworkStore.shared.contains($0) ? $0 : nil },
                progress: LiveProgress.parse(params["progress"])
            )
            let key = Self.stateKey(action, params["parameters"].object ?? [:])
            guard states[id]?[key] != next, states[id]?[key] != nil || (states[id]?.count ?? 0) < 2_000 else { return }
            states[id, default: [:]][key] = next
            onStateChange()
        case "options.set":
            guard let key = params["key"].string else { return }
            let next = (params["options"].array ?? []).prefix(1_000).compactMap { entry -> PluginField.Option? in
                guard let value = entry["value"].string, value.count <= 200, let title = entry["title"].string else { return nil }
                return PluginField.Option(value: value, title: String(title.prefix(100)))
            }
            if options[id]?[key] != next { options[id, default: [:]][key] = next }
        case "log":
            guard let message = params["message"].string else { return }
            logs[id] = Array(((logs[id] ?? []) + [String(message.prefix(300))]).suffix(20))
        default:
            break
        }
    }

    private func readInstalled(_ id: String) throws -> PluginPackage {
        let root = folder(id)
        var files: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(atPath: root.path(percentEncoded: false))
        while let path = enumerator?.nextObject() as? String {
            let type = enumerator?.fileAttributes?[.type] as? FileAttributeType
            if type == .typeDirectory || path.hasSuffix(".DS_Store") { continue }
            files[path] = try Data(contentsOf: root.appending(path: path))
        }
        return try PluginPackage.load(files: files, appVersion: appVersion, trustedKeys: trustedKeys)
    }

    private func folder(_ id: String) -> URL { directory.appending(path: "Plugins/\(id)") }

    private func settingsURL(_ id: String) -> URL { directory.appending(path: "PluginData/\(id).json") }

    private func secretValues(_ id: String) -> [String: JSONValue] {
        guard let data = try? secrets(id).read() else { return [:] }
        return (try? JSONDecoder().decode([String: JSONValue].self, from: data)) ?? [:]
    }

    private func persist() throws {
        try JSONEncoder().encode(plugins.map(\.record)).write(to: indexURL, options: .atomic)
    }

    private func save() {
        do {
            try persist()
        } catch {
            lastError = error.localizedDescription
        }
    }
}
