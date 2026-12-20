import Foundation

enum PluginPermission: String, Codable, CaseIterable, Sendable {
    case keyboard, media, apps, shell, network, notifications, nowPlaying

    var title: String {
        switch self {
        case .keyboard: "Tastendrücke senden (kann alles, was deine Tastatur kann)"
        case .media: "Lautstärke und Medienwiedergabe steuern"
        case .apps: "Apps öffnen"
        case .shell: "Von dir ausgewählte Skriptdateien ausführen"
        case .network: "Verbindungen zu den genannten Servern und Geräten, auch im Heimnetz und unverschlüsselt (HTTP)"
        case .notifications: "Mitteilungen anzeigen"
        case .nowPlaying: "Sehen, was in deiner Musik-App läuft (Titel, Interpret, Cover)"
        }
    }
}

struct PluginField: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case text, number, choice, toggle, file
    }

    struct Option: Codable, Equatable, Sendable, Hashable {
        var value: String
        var title: String
    }

    var key: String
    var type: Kind
    var title: String
    var `default`: JSONValue?
    var options: [Option]?
    var min: Double?
    var max: Double?
    var secret: Bool?
    var host: Bool?
    var dynamic: Bool?

    var id: String { key }
    var isSecret: Bool { secret == true }
    var isHost: Bool { host == true }
    /// Die Auswahl liefert das Plugin zur Laufzeit über `padly.setOptions`.
    var isDynamic: Bool { dynamic == true }

    var fallback: JSONValue {
        if let value = `default`, accepts(value) { return value }
        switch type {
        case .text, .file: return .string("")
        case .number: return .number(min ?? 0)
        case .toggle: return .bool(false)
        case .choice: return .string(options?.first?.value ?? "")
        }
    }

    func accepts(_ value: JSONValue) -> Bool {
        switch type {
        case .text:
            (value.string?.count ?? Int.max) <= 2_000
        case .file:
            value.string.map { $0.isEmpty || ($0.hasPrefix("/") && $0.count <= 1_024) } ?? false
        case .number:
            value.number.map { $0.isFinite && $0 >= (min ?? -1e12) && $0 <= (max ?? 1e12) } ?? false
        case .toggle:
            value.bool != nil
        case .choice:
            value.string.map { chosen in
                isDynamic ? chosen.count <= 200 : options?.contains { $0.value == chosen } ?? false
            } ?? false
        }
    }
}

struct PluginAction: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var symbol: String
    var icon: String?
    var permissions: [PluginPermission]?
    var parameters: [PluginField]?
}

struct PluginManifest: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var version: String
    var minAppVersion: String
    var description: String?
    var author: String?
    var origin: String?
    var main: String
    var permissions: [PluginPermission]
    var networkHosts: [String]?

    var hasHostSetting: Bool { settings?.contains(where: \.isHost) == true }

    /// Feste Server aus dem Paket plus die Adressen, die der Nutzer am Mac eingetragen hat.
    func allowedHosts(settings values: [String: JSONValue]) -> Set<String> {
        let entered = (settings ?? []).filter(\.isHost).compactMap { field in
            values[field.key]?.string.flatMap { URL(string: $0)?.host()?.lowercased() }
        }
        return Set(networkHosts ?? []).union(entered.filter(ManifestValidator.isValidHost))
    }
    var actions: [PluginAction]
    var settings: [PluginField]?
    var files: [String: String]

    func action(_ id: String) -> PluginAction? {
        actions.first { $0.id == id }
    }
}

struct PluginError: Error, LocalizedError, Equatable {
    var reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

enum ManifestValidator {
    static func decode(_ data: Data, appVersion: String) throws -> PluginManifest {
        guard data.count <= 200_000 else { throw PluginError("manifest.json ist zu groß.") }
        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch {
            throw PluginError("manifest.json ist unvollständig oder enthält unbekannte Werte.")
        }
        try validate(manifest, appVersion: appVersion)
        return manifest
    }

    static func validate(_ manifest: PluginManifest, appVersion: String) throws {
        try require(isValidPluginID(manifest.id), "Die Plugin-ID muss in Reverse-DNS-Schreibweise sein.")
        try require(!manifest.name.isEmpty && manifest.name.count <= 60, "Der Name ist leer oder zu lang.")
        try require(isValidVersion(manifest.version) && isValidVersion(manifest.minAppVersion), "Versionen müssen die Form 1.2.3 haben.")
        try require(!isNewer(manifest.minAppVersion, than: appVersion), "Das Plugin braucht Padly \(manifest.minAppVersion) oder neuer.")
        try require(isSafePath(manifest.main) && manifest.main.hasSuffix(".js"), "Der Code-Pfad ist ungültig.")
        try require(manifest.files[manifest.main] != nil, "Für den Code fehlt die Prüfsumme.")
        try require(manifest.files.keys.allSatisfy(isSafePath), "Ein Dateipfad ist ungültig.")
        try require(manifest.files.values.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }, "Eine Prüfsumme ist kein SHA-256-Wert.")
        try require(Set(manifest.permissions).count == manifest.permissions.count, "Berechtigungen sind doppelt.")
        let hosts = manifest.networkHosts ?? []
        try require(hosts.count <= 10 && hosts.allSatisfy(isValidHost), "Ein Servername ist ungültig.")
        try require(manifest.permissions.contains(.network) == (!hosts.isEmpty || manifest.hasHostSetting), "Netzwerkzugriff braucht networkHosts oder ein Adressfeld in den Einstellungen.")
        try require((1...30).contains(manifest.actions.count), "Ein Plugin braucht 1 bis 30 Aktionen.")
        try require(Set(manifest.actions.map(\.id)).count == manifest.actions.count, "Aktions-IDs sind doppelt.")
        for action in manifest.actions {
            try require(isValidKey(action.id), "Eine Aktions-ID ist ungültig.")
            try require(!action.title.isEmpty && action.title.count <= 40, "Ein Aktionstitel ist leer oder zu lang.")
            try require(ConfigValidator.isValidSymbol(action.symbol), "Ein Symbolname ist ungültig.")
            try require(action.icon.map { manifest.files[$0] != nil && $0.hasPrefix("assets/") && $0.hasSuffix(".png") } ?? true, "Ein Icon fehlt.")
            try require(Set(action.permissions ?? []).isSubset(of: manifest.permissions), "Eine Aktion verlangt mehr Rechte als das Plugin.")
            try validate(action.parameters ?? [], allowsSecrets: false)
        }
        try validate(manifest.settings ?? [], allowsSecrets: true)
    }

    private static func validate(_ fields: [PluginField], allowsSecrets: Bool) throws {
        try require(fields.count <= 30, "Zu viele Felder.")
        try require(Set(fields.map(\.key)).count == fields.count, "Feldschlüssel sind doppelt.")
        for field in fields {
            try require(isValidKey(field.key) && !field.title.isEmpty, "Ein Feld ist unvollständig.")
            try require(field.type != .choice || field.isDynamic || !(field.options ?? []).isEmpty, "Ein Auswahlfeld hat keine Optionen.")
            try require(!field.isSecret || (allowsSecrets && field.type == .text), "Geheimnisse sind nur als Text in den Einstellungen erlaubt.")
            try require(allowsSecrets || field.type != .file, "Dateipfade sind nur in den Einstellungen erlaubt.")
            try require(!field.isDynamic || field.type == .choice, "Nur Auswahlfelder können zur Laufzeit gefüllt werden.")
            try require(!field.isHost || (allowsSecrets && field.type == .text && !field.isSecret), "Adressfelder sind nur als sichtbarer Text in den Einstellungen erlaubt.")
            // Ohne Vorgabe: Nur was der Nutzer selbst einträgt, gibt eine Adresse frei.
            try require(!field.isHost || field.default == nil, "Adressfelder dürfen keinen Vorgabewert haben.")
            try require(field.type != .file || field.default == nil, "Dateipfade dürfen keinen Vorgabewert haben.")
        }
    }

    static func isValidPluginID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return id.count <= 100 && parts.count >= 3 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
        }
    }

    static func isValidKey(_ key: String) -> Bool {
        !key.isEmpty && key.count <= 40 && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func isSafePath(_ path: String) -> Bool {
        !path.isEmpty && path.count <= 200 && !path.hasPrefix("/") && !path.contains("\\")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func isValidHost(_ host: String) -> Bool {
        if let bytes = NetworkPolicy.ipv4Bytes(host) {
            return bytes[0] != 127 && NetworkPolicy.isAllowed(address: bytes)
        }
        var numeric = in_addr()
        if inet_aton(host, &numeric) != 0 { return false }
        return host.contains(".") && host.count <= 253 && !host.hasPrefix(".") && !host.hasSuffix(".")
            && host.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "." || $0 == "-") }
            && host.contains { $0.isLetter }
    }

    static func isValidVersion(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return (1...3).contains(parts.count) && parts.allSatisfy { Int($0).map { $0 >= 0 } ?? false }
    }

    static func isNewer(_ left: String, than right: String) -> Bool {
        left.compare(right, options: .numeric) == .orderedDescending
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw PluginError(message) }
    }
}
