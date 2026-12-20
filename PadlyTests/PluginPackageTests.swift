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

    func testArchiveRejectsTraversalAndGarbage() {
        XCTAssertThrowsError(try ZipArchive.read(TestPlugin.zip(["../evil": Data("x".utf8)])))
        XCTAssertThrowsError(try ZipArchive.read(TestPlugin.zip(["/etc/evil": Data("x".utf8)])))
        XCTAssertThrowsError(try ZipArchive.read(Data(repeating: 7, count: 100)))
        var broken = TestPlugin.zip(["a": Data("x".utf8)])
        broken.removeFirst(10)
        XCTAssertThrowsError(try ZipArchive.read(broken))
    }

    func testShippedExampleIsValid() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Examples/Uhr.padplug")
        let package = try PluginPackage.open(url, appVersion: "1.0")
        XCTAssertEqual(package.manifest.id, "de.jan-luca.uhr")
    }
}
