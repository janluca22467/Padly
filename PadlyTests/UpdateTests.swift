import CryptoKit
import XCTest
@testable import Padly

private final class Server: @unchecked Sendable {
    var files: [String: Data] = [:]

    var fetch: Download {
        { url, limit in
            guard let data = self.files[url.lastPathComponent] else { throw DownloadError.missing }
            guard data.count <= limit else { throw DownloadError.tooLarge }
            return data
        }
    }
}

@MainActor
final class UpdateTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private var trusted: Set<String> { [key.publicKey.rawRepresentation.base64EncodedString()] }
    private let server = Server()
    private var directory: URL!

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "PadlyUpdate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func release(_ version: String, _ data: Data) throws -> AppRelease {
        var release = AppRelease(version: version, file: "Padly.zip", sha256: PluginPackage.sha256(data), signature: "")
        release.signature = try key.signature(for: release.signedMessage).base64EncodedString()
        server.files["update.json"] = try JSONEncoder().encode(release)
        server.files["Padly.zip"] = data
        return release
    }

    private var updater: AppUpdater {
        AppUpdater(trustedKeys: trusted, fetch: server.fetch)
    }

    func testOnlyNewerAndSignedReleasesAreOffered() async throws {
        do {
            _ = try await updater.latest(newerThan: "1.0")
            XCTFail("fehlende Datei angenommen")
        } catch {}
        var release = try release("1.2", Data("x".utf8))
        let found = try await updater.latest(newerThan: "1.1")
        XCTAssertEqual(found, release)
        let same = try await updater.latest(newerThan: "1.2")
        XCTAssertNil(same)
        release.version = "9.0"
        server.files["update.json"] = try JSONEncoder().encode(release)
        do {
            _ = try await updater.latest(newerThan: "1.1")
            XCTFail("manipulierte Version angenommen")
        } catch {}
    }

    func testAppIsReplacedAndOldVersionKept() async throws {
        let manager = FileManager.default
        let current = directory.appending(path: "Padly.app", directoryHint: .isDirectory)
        try manager.copyItem(at: Bundle.main.bundleURL, to: current)
        try? manager.removeItem(at: current.appending(path: "Contents/PlugIns"))
        try sign(current)
        let version = try XCTUnwrap(AppUpdater.version(of: current))

        let source = directory.appending(path: "quelle/Padly.app", directoryHint: .isDirectory)
        try manager.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: current, to: source)
        let plist = source.appending(path: "Contents/Info.plist")
        let info = try XCTUnwrap(NSMutableDictionary(contentsOf: plist))
        info["CFBundleShortVersionString"] = "99.0"
        info.write(to: plist, atomically: true)
        try sign(source)
        let archive = directory.appending(path: "neu.zip")
        try shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", source.path, archive.path])

        let next = try release("99.0", try Data(contentsOf: archive))
        let backups = directory.appending(path: "Sicherungen")
        let backup = try await updater.install(next, replacing: current, backups: backups)
        XCTAssertEqual(AppUpdater.version(of: current), "99.0")
        XCTAssertEqual(AppUpdater.version(of: backup), version)

        server.files["Padly.zip"] = Data("kaputt".utf8)
        do {
            try await updater.install(next, replacing: current, backups: backups)
            XCTFail("falsche Datei angenommen")
        } catch {}
        XCTAssertEqual(AppUpdater.version(of: current), "99.0")
    }

    private func sign(_ app: URL) throws {
        try shell("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--identifier", "de.janluca.padly", "-r=designated => identifier \"de.janluca.padly\"", app.path])
    }

    private func shell(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, tool)
    }

    private func package(_ version: String, code: String = "padly.register({ actions: { run() {} } });", permissions: [String] = []) throws -> (Data, PluginPackage) {
        var files = try TestPlugin.files(code: code, permissions: permissions) { $0["version"] = version }
        let envelope = [
            "publicKey": key.publicKey.rawRepresentation.base64EncodedString(),
            "signature": try key.signature(for: XCTUnwrap(files["manifest.json"])).base64EncodedString()
        ]
        files[PluginTrust.fileName] = try JSONEncoder().encode(envelope)
        return (TestPlugin.zip(files), try PluginPackage.load(files: files, appVersion: "1.0", trustedKeys: trusted))
    }

    private func publish(_ version: String, code: String = "padly.register({ actions: { run() {} } });", permissions: [String] = []) throws {
        let (data, _) = try package(version, code: code, permissions: permissions)
        let entry = LibraryEntry(id: "de.example.test", name: "Test", version: version, description: "", package: "test.padplug", sha256: PluginPackage.sha256(data))
        server.files["index.json"] = try JSONEncoder().encode(["plugins": [entry]])
        server.files["test.padplug"] = data
    }

    private func center() throws -> (UpdateCenter, PluginManager) {
        let manager = PluginManager(
            directory: directory.appending(path: "daten"),
            executable: try XCTUnwrap(Bundle.main.executableURL),
            appVersion: "1.0",
            system: FakeSystem(),
            secrets: { _ in MemoryStorage() },
            trustedKeys: trusted
        )
        let library = PluginLibrary(fetch: server.fetch, trustedKeys: trusted)
        let center = UpdateCenter(plugins: manager, backups: manager.backupDirectory, library: library, updater: updater)
        return (center, manager)
    }

    func testPluginIsUpdatedWithBackupAndRolledBackWhenBroken() async throws {
        let (center, manager) = try center()
        defer { manager.stopAll() }
        try manager.install(try package("1.0.0").1)

        try publish("1.1.0")
        await center.check(manual: false)
        XCTAssertEqual(manager.plugin("de.example.test")?.manifest?.version, "1.1.0", center.report.joined())
        let backups = manager.backupDirectory.appending(path: "plugins/de.example.test")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).count, 1)

        try publish("1.2.0", code: "throw new Error('kaputt');")
        await center.check(manual: false)
        XCTAssertEqual(manager.plugin("de.example.test")?.manifest?.version, "1.1.0", center.report.joined())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).count, 3)

        try publish("1.3.0", permissions: ["media"])
        await center.check(manual: false)
        XCTAssertEqual(manager.plugin("de.example.test")?.manifest?.version, "1.1.0")
        XCTAssertEqual(center.offers.map(\.entry.version), ["1.3.0"])
    }
}
