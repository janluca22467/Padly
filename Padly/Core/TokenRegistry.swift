import CryptoKit
import Foundation
import Observation
import Security

struct PairedDevice: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var tokenHash: Data
    var createdAt: Date
    var lastSeen: Date
}

@MainActor
protocol SecretStorage {
    func read() throws -> Data?
    func write(_ data: Data) throws
}

enum SecretError: Error, LocalizedError {
    case keychain(OSStatus)
    case randomness

    var errorDescription: String? {
        switch self {
        case .keychain(let status): "Schlüsselbund-Fehler \(status)."
        case .randomness: "Es konnte kein Zufallswert erzeugt werden."
        }
    }
}

struct KeychainStorage: SecretStorage {
    var service = "de.janluca.padly"
    var account = "paired-devices"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecretError.keychain(status) }
        return result as? Data
    }

    func write(_ data: Data) throws {
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecretError.keychain(status) }
    }
}

@MainActor
@Observable
final class TokenRegistry {
    static let maximumDevices = 20
    static let unusedLimit: TimeInterval = 90 * 24 * 3600

    private(set) var devices: [PairedDevice] = []
    private(set) var lastError: String?
    @ObservationIgnored private let storage: SecretStorage

    init(storage: SecretStorage) {
        self.storage = storage
        do {
            if let data = try storage.read() {
                devices = try JSONDecoder().decode([PairedDevice].self, from: data)
            }
        } catch {
            lastError = "Gekoppelte Geräte konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    func issue(name: String) throws -> (device: PairedDevice, token: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw SecretError.randomness }
        let token = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let cleaned = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let device = PairedDevice(
            id: UUID(),
            name: cleaned.isEmpty ? "Unbenanntes Gerät" : cleaned,
            tokenHash: Self.hash(token),
            createdAt: Date(),
            lastSeen: Date()
        )
        let next = Array((devices + [device]).suffix(Self.maximumDevices))
        try save(next)
        return (device, token)
    }

    func authenticate(_ token: String) -> PairedDevice? {
        guard !token.isEmpty, token.utf8.count <= 128 else { return nil }
        let hash = Self.hash(token)
        guard let index = devices.firstIndex(where: { $0.tokenHash == hash }) else { return nil }
        if Date().timeIntervalSince(devices[index].lastSeen) > Self.unusedLimit {
            revoke(devices[index].id)
            return nil
        }
        if Date().timeIntervalSince(devices[index].lastSeen) > 60 {
            var next = devices
            next[index].lastSeen = Date()
            try? save(next)
        }
        return devices[index]
    }

    func isValid(_ id: UUID) -> Bool {
        devices.contains { $0.id == id }
    }

    func revoke(_ id: UUID) {
        let next = devices.filter { $0.id != id }
        do {
            try save(next)
        } catch {
            devices = next
            lastError = "Entfernen konnte nicht gespeichert werden: \(error.localizedDescription)"
        }
    }

    private func save(_ next: [PairedDevice]) throws {
        try storage.write(try JSONEncoder().encode(next))
        devices = next
    }

    private static func hash(_ token: String) -> Data {
        Data(SHA256.hash(data: Data(token.utf8)))
    }
}
