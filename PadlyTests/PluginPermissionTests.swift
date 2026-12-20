import XCTest
@testable import Padly

@MainActor
final class PluginPermissionTests: XCTestCase {
    private let system = FakeSystem()
    private var chosenFile = ""

    private func host(permissions: [String], approved: Set<PluginPermission>) throws -> PluginHost {
        let files = try TestPlugin.files(code: "1", permissions: permissions) { manifest in
            if permissions.contains("network") { manifest["networkHosts"] = ["api.example.com"] }
            manifest["settings"] = [["key": "script", "type": "file", "title": "Skript"]]
        }
        let manifest = try PluginPackage.load(files: files, appVersion: "1.0").manifest
        return PluginHost(manifest: manifest, approved: approved, settings: { ["script": .string(self.chosenFile)] }, system: system)
    }

    private func expectDenied(_ host: PluginHost, _ method: String, _ params: JSONValue = .null, userInitiated: Bool = true, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await host.handle(method: method, params: params, userInitiated: userInitiated)
            XCTFail("\(method) wurde erlaubt", file: file, line: line)
        } catch {
            XCTAssertTrue(error is PluginError, file: file, line: line)
        }
    }

    func testCallsWithoutApprovedPermissionAreDenied() async throws {
        let declaredOnly = try host(permissions: ["keyboard"], approved: [])
        await expectDenied(declaredOnly, "host.keyboard.send", .object(["keyCode": .number(1)]))
        let undeclared = try host(permissions: [], approved: [.keyboard])
        await expectDenied(undeclared, "host.keyboard.send", .object(["keyCode": .number(1)]))
        await expectDenied(undeclared, "host.exec", .object(["command": .string("ls")]))
        XCTAssertTrue(system.performed.isEmpty)
    }

    func testInputNeedsButtonPress() async throws {
        let host = try host(permissions: ["keyboard", "notifications"], approved: [.keyboard, .notifications])
        await expectDenied(host, "host.keyboard.send", .object(["keyCode": .number(1)]), userInitiated: false)
        _ = try await host.handle(method: "host.keyboard.send", params: .object(["keyCode": .number(1)]), userInitiated: true)
        _ = try await host.handle(method: "host.notify", params: .object(["title": .string("Hallo")]), userInitiated: false)
        XCTAssertEqual(system.performed.count, 1)
        XCTAssertEqual(system.notifications, ["Hallo"])
    }

    func testShellOnlyRunsFileChosenByUser() async throws {
        let host = try host(permissions: ["shell"], approved: [.shell])
        await expectDenied(host, "host.shell.run", .object(["setting": .string("script")]))
        await expectDenied(host, "host.shell.run", .object(["setting": .string("/bin/sh")]))
        chosenFile = "/usr/bin/true"
        _ = try await host.handle(method: "host.shell.run", params: .object(["setting": .string("script"), "path": .string("/bin/sh")]), userInitiated: true)
        XCTAssertEqual(system.scripts, ["/usr/bin/true"])
    }

    func testNetworkIsLimitedToDeclaredHosts() async throws {
        let host = try host(permissions: ["network"], approved: [.network])
        for url in ["ftp://api.example.com", "http://evil.example.com", "https://evil.example.com", "https://127.0.0.1", "file:///etc/passwd", "https://user@api.example.com"] {
            await expectDenied(host, "host.network.fetch", .object(["url": .string(url)]))
        }
        _ = try await host.handle(method: "host.network.fetch", params: .object(["url": .string("http://api.example.com/v1")]), userInitiated: false)
        let reply = try await host.handle(method: "host.network.fetch", params: .object(["url": .string("https://api.example.com/v1")]), userInitiated: false)
        XCTAssertEqual(reply["status"].number, 200)
    }
}
