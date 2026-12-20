import CryptoKit
import XCTest
@testable import Padly

final class PluginPackageTests: XCTestCase {
    private func load(_ files: [String: Data]) throws -> PluginPackage {
        try PluginPackage.load(files: files, appVersion: "1.0")
    }

    func testValidPackageLoadsFromArchive() throws {
        let files = try TestPlugin.files(code: "padly.register({});")
        let package = try load(ZipArchive.read(TestPlugin.zip(files)))
        XCTAssertEqual(package.manifest.id, "de.example.test")
    }

    func testManifestRulesAreEnforced() throws {
        let changes: [(inout [String: Any]) -> Void] = [
            { $0["id"] = "test" },
            { $0["id"] = "de.example.../x" },
            { $0["minAppVersion"] = "9.0" },
            { $0["permissions"] = ["root"] },
            { $0["permissions"] = ["network"] },
            { $0["networkHosts"] = ["example.com"] },
            { $0["main"] = "../plugin.js" },
            { $0["actions"] = [] },
            { $0["actions"] = [["id": "run", "title": "Los", "symbol": "play.fill", "permissions": ["shell"]]] },
            { $0["settings"] = [["key": "pfad", "type": "file", "title": "Pfad", "default": "/bin/sh"]] },
            { $0["settings"] = [["key": "a", "type": "html", "title": "A"]] }
        ]
        for (index, change) in changes.enumerated() {
            XCTAssertThrowsError(try load(TestPlugin.files(code: "1", change: change)), "Fall \(index)")
        }
    }

    func testHashMismatchAndExtraFilesAreRejected() throws {
        var files = try TestPlugin.files(code: "padly.register({});")
        var tampered = files
        tampered["plugin.js"] = Data("böse".utf8)
        XCTAssertThrowsError(try load(tampered))
        files["extra.js"] = Data()
        XCTAssertThrowsError(try load(files))
    }

    func testArchiveRejectsTraversalAndGarbage() throws {
        XCTAssertThrowsError(try ZipArchive.read(TestPlugin.zip(["../evil": Data("x".utf8)])))
        XCTAssertThrowsError(try ZipArchive.read(TestPlugin.zip(["/etc/evil": Data("x".utf8)])))
        for declared in [0, 5] {
            var empty = TestPlugin.zip(["a.js": Data()])
            let central = try XCTUnwrap(empty.firstRange(of: Data([0x50, 0x4b, 0x01, 0x02]))).lowerBound
            for (method, size) in [(8, 22), (central + 10, central + 24)] {
                empty[empty.startIndex + method] = 8
                empty[empty.startIndex + size] = UInt8(declared)
            }
            if declared == 0 {
                XCTAssertEqual(try ZipArchive.read(empty)["a.js"], Data())
            } else {
                XCTAssertThrowsError(try ZipArchive.read(empty))
            }
        }
        XCTAssertThrowsError(try ZipArchive.read(Data(repeating: 7, count: 100)))
        var broken = TestPlugin.zip(["a": Data("x".utf8)])
        broken.removeFirst(10)
        XCTAssertThrowsError(try ZipArchive.read(broken))
    }

    private func signed(_ key: Curve25519.Signing.PrivateKey) throws -> [String: Data] {
        var files = try TestPlugin.files(code: "padly.register({});")
        let envelope = [
            "publicKey": key.publicKey.rawRepresentation.base64EncodedString(),
            "signature": try key.signature(for: XCTUnwrap(files["manifest.json"])).base64EncodedString()
        ]
        files[PluginTrust.fileName] = try JSONEncoder().encode(envelope)
        return files
    }

    func testSignatureIsChecked() throws {
        let key = Curve25519.Signing.PrivateKey()
        let trusted: Set<String> = [key.publicKey.rawRepresentation.base64EncodedString()]
        var files = try signed(key)
        XCTAssertEqual(try PluginPackage.load(files: files, appVersion: "1.0", trustedKeys: trusted).signature, .trusted)
        guard case .unknown = try load(files).signature else { return XCTFail("unbekannt erwartet") }
        files["manifest.json"]?.append(Data(" ".utf8))
        XCTAssertThrowsError(try load(files))
    }

    func testLibraryRequiresTrustedSignatureAndMatchingHash() throws {
        let key = Curve25519.Signing.PrivateKey()
        let trusted: Set<String> = [key.publicKey.rawRepresentation.base64EncodedString()]
        let data = TestPlugin.zip(try signed(key))
        var entry = LibraryEntry(id: "de.example.test", name: "Test", version: "1.0.0", description: "", package: "packages/test.padplug", sha256: PluginPackage.sha256(data))
        XCTAssertNoThrow(try PluginLibrary.verify(data, entry: entry, appVersion: "1.0", trustedKeys: trusted))
        XCTAssertThrowsError(try PluginLibrary.verify(data, entry: entry, appVersion: "1.0"))
        let unsigned = TestPlugin.zip(try TestPlugin.files(code: "1"))
        entry.sha256 = PluginPackage.sha256(unsigned)
        XCTAssertThrowsError(try PluginLibrary.verify(unsigned, entry: entry, appVersion: "1.0", trustedKeys: trusted))
        entry.sha256 = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try PluginLibrary.verify(data, entry: entry, appVersion: "1.0", trustedKeys: trusted))
    }

    func testNetworkHostsAllowHomeNetworkOnlyForAddresses() {
        for host in ["api.example.com", "drucker.local", "192.168.1.50", "10.0.0.2", "172.16.4.1"] {
            XCTAssertTrue(ManifestValidator.isValidHost(host), host)
        }
        for host in ["127.0.0.1", "8.8.8.8", "169.254.1.1", "localhost", "drucker", ".local", "example.com.", "999.1.1.1"] {
            XCTAssertFalse(ManifestValidator.isValidHost(host), host)
        }
    }

    func testLibraryImagePathsAreRestricted() throws {
        XCTAssertTrue(PluginLibrary.isImagePath("images/uhr.png"))
        for path in ["../geheim.png", "/etc/uhr.png", "images/uhr.svg", "https://example.com/uhr.png/"] {
            XCTAssertFalse(PluginLibrary.isImagePath(path), path)
        }
        let index = Data(#"{"plugins":[{"id":"de.example.test","name":"Test","version":"1.0.0","description":"","package":"packages/test.padplug","sha256":"00"}]}"#.utf8)
        XCTAssertNil(try PluginLibrary.parse(index).first?.image)
    }

    func testShippedExampleIsValid() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Examples/Uhr.padplug")
        let package = try PluginPackage.open(url, appVersion: "1.0")
        XCTAssertEqual(package.manifest.id, "de.jan-luca.uhr")
        XCTAssertEqual(package.signature, .trusted)
    }

    func testDynamicChoiceNeedsNoOptions() throws {
        let files = try TestPlugin.files(code: "1", permissions: []) { manifest in
            manifest["settings"] = [["key": "device", "type": "choice", "title": "Gerät", "dynamic": true]]
        }
        let field = try XCTUnwrap(PluginPackage.load(files: files, appVersion: "1.0").manifest.settings?.first)
        XCTAssertTrue(field.accepts(.string("light.kitchen")))
        XCTAssertEqual(field.fallback, .string(""))
    }
}
