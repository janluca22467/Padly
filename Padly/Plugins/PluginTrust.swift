import CryptoKit
import Foundation

enum PluginSignature: Equatable, Sendable {
    case unsigned
    case trusted
    case unknown(fingerprint: String)
}

enum PluginTrust {
    static let fileName = "signature.json"
    static let trustedKeys: Set<String> = ["11zl4LhTyhqTOB6lf2WQD85T7TA+eGpu3Seck1EHn6I="]

    private struct Envelope: Decodable {
        var publicKey: String
        var signature: String
    }

    static func verify(_ files: [String: Data], trustedKeys: Set<String>) throws -> PluginSignature {
        guard let data = files[fileName] else { return .unsigned }
        guard let manifest = files["manifest.json"],
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              let keyData = Data(base64Encoded: envelope.publicKey),
              let signature = Data(base64Encoded: envelope.signature),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: manifest) else {
            throw PluginError("Die Signatur des Pakets ist ungültig.")
        }
        if trustedKeys.contains(envelope.publicKey) { return .trusted }
        return .unknown(fingerprint: String(PluginPackage.sha256(keyData).prefix(16)))
    }
}
