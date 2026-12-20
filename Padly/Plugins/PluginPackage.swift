import CryptoKit
import Darwin
import Foundation

struct PluginPackage: Sendable {
    var manifest: PluginManifest
    var files: [String: Data]
    var digest: String
    var signature: PluginSignature

    static let maximumCodeBytes = 300_000

    static func load(files: [String: Data], appVersion: String, trustedKeys: Set<String> = PluginTrust.trustedKeys) throws -> PluginPackage {
        guard let manifestData = files["manifest.json"] else { throw PluginError("manifest.json fehlt.") }
        let manifest = try ManifestValidator.decode(manifestData, appVersion: appVersion)
        let payload = Set(files.keys).subtracting(["manifest.json", PluginTrust.fileName])
        guard payload == Set(manifest.files.keys) else { throw PluginError("Dateiliste und Paketinhalt stimmen nicht überein.") }
        for (path, expected) in manifest.files {
            guard let content = files[path], sha256(content) == expected.lowercased() else {
                throw PluginError("Die Prüfsumme von \(path) stimmt nicht.")
            }
        }
        guard (files[manifest.main]?.count ?? 0) <= maximumCodeBytes else { throw PluginError("Der Plugin-Code ist zu groß.") }
        return PluginPackage(manifest: manifest, files: files, digest: sha256(manifestData), signature: try PluginTrust.verify(files, trustedKeys: trustedKeys))
    }

    static func open(_ url: URL, appVersion: String) throws -> PluginPackage {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= ZipArchive.maximumArchiveBytes else { throw PluginError("Das Paket ist zu groß.") }
        return try load(files: ZipArchive.read(Data(contentsOf: url)), appVersion: appVersion)
    }

    static func isDownloaded(_ url: URL) -> Bool {
        getxattr(url.path(percentEncoded: false), "com.apple.quarantine", nil, 0, 0, 0) >= 0
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
