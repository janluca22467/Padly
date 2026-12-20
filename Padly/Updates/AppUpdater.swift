import CryptoKit
import Foundation
import Security

struct AppRelease: Codable, Equatable, Sendable {
    var version: String
    var file: String
    var sha256: String
    var signature: String
    var notes: String?

    var signedMessage: Data { Data("padly-app\n\(version)\n\(sha256.lowercased())".utf8) }

    func isSigned(by trustedKeys: Set<String>) -> Bool {
        guard let signature = Data(base64Encoded: signature) else { return false }
        return trustedKeys.contains { text in
            guard let data = Data(base64Encoded: text), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: data) else { return false }
            return key.isValidSignature(signature, for: signedMessage)
        }
    }
}

struct AppUpdater: Sendable {
    static let standard = URL(string: "https://raw.githubusercontent.com/janluca22467/padly-releases/main/")!
    static let maximumArchiveBytes = 100_000_000

    var base = AppUpdater.standard
    var trustedKeys = PluginTrust.trustedKeys
    var fetch: Download = Downloader.load

    func latest(newerThan current: String) async throws -> AppRelease? {
        let data: Data
        do {
            data = try await fetch(base.appending(path: "update.json"), 20_000)
        } catch DownloadError.missing {
            throw PluginError("Es ist noch keine Version veröffentlicht.")
        }
        guard let release = try? JSONDecoder().decode(AppRelease.self, from: data),
              ManifestValidator.isValidVersion(release.version),
              ManifestValidator.isSafePath(release.file), release.file.hasSuffix(".zip") else {
            throw PluginError("Die Update-Information ist beschädigt.")
        }
        guard release.isSigned(by: trustedKeys) else { throw PluginError("Die Update-Information ist nicht gültig signiert.") }
        return ManifestValidator.isNewer(release.version, than: current) ? release : nil
    }

    @discardableResult
    func install(_ release: AppRelease, replacing app: URL, backups: URL) async throws -> URL {
        let manager = FileManager.default
        let folder = app.deletingLastPathComponent()
        guard !app.path.contains("/AppTranslocation/"), manager.isWritableFile(atPath: folder.path(percentEncoded: false)) else {
            throw PluginError("Padly liegt an einem Ort, an dem es sich nicht ersetzen kann. Verschiebe die App in den Programme-Ordner.")
        }
        let data = try await fetch(base.appending(path: release.file), Self.maximumArchiveBytes)
        guard release.isSigned(by: trustedKeys), PluginPackage.sha256(data) == release.sha256.lowercased() else {
            throw PluginError("Die heruntergeladene Datei passt nicht zur Signatur.")
        }
        let work = URL.temporaryDirectory.appending(path: "PadlyUpdate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        let archive = work.appending(path: "Padly.zip")
        try data.write(to: archive)
        let unpacked = work.appending(path: "neu", directoryHint: .isDirectory)
        try Self.run("/usr/bin/ditto", ["-x", "-k", archive.path(percentEncoded: false), unpacked.path(percentEncoded: false)])
        let fresh = unpacked.appending(path: "Padly.app", directoryHint: .isDirectory)
        try Self.check(fresh, version: release.version, against: app)

        let stamp = Self.stamp()
        let staging = folder.appending(path: ".Padly-\(stamp).app", directoryHint: .isDirectory)
        try manager.copyItem(at: fresh, to: staging)
        try manager.createDirectory(at: backups, withIntermediateDirectories: true)
        let aside = folder.appending(path: ".Padly-alt-\(stamp).app", directoryHint: .isDirectory)
        do {
            try manager.moveItem(at: app, to: aside)
        } catch {
            try? manager.removeItem(at: staging)
            throw PluginError("Die bisherige App ließ sich nicht sichern: \(error.localizedDescription)")
        }
        do {
            try manager.moveItem(at: staging, to: app)
        } catch {
            try? manager.moveItem(at: aside, to: app)
            throw PluginError("Die neue App ließ sich nicht einsetzen: \(error.localizedDescription)")
        }
        let backup = backups.appending(path: "Padly-\(Self.version(of: aside) ?? "alt")-\(stamp).app", directoryHint: .isDirectory)
        do {
            try manager.copyItem(at: aside, to: backup)
        } catch {
            return aside
        }
        try? manager.removeItem(at: aside)
        return backup
    }

    static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: Date())
    }

    static func version(of app: URL) -> String? {
        info(of: app)?["CFBundleShortVersionString"] as? String
    }

    private static func info(of app: URL) -> [String: Any]? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) as? [String: Any]
    }

    static func check(_ app: URL, version: String, against current: URL) throws {
        guard let info = info(of: app),
              info["CFBundleIdentifier"] as? String == Self.info(of: current)?["CFBundleIdentifier"] as? String,
              info["CFBundleShortVersionString"] as? String == version else {
            throw PluginError("Das Update enthält nicht die erwartete App.")
        }
        var running: SecStaticCode?
        var candidate: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(current as CFURL, [], &running) == errSecSuccess, let running,
              SecCodeCopyDesignatedRequirement(running, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) == errSecSuccess, let candidate,
              SecStaticCodeCheckValidity(candidate, flags, requirement) == errSecSuccess else {
            throw PluginError("Die Code-Signatur des Updates passt nicht zu dieser App.")
        }
    }

    static func relaunch(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app.path(percentEncoded: false)]
        try process.run()
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw PluginError("Das Update ließ sich nicht entpacken.") }
    }
}
