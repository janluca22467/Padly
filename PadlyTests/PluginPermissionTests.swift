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

    func testNowPlayingNeedsPermissionAndKnownProvider() async throws {
        let denied = try host(permissions: ["media"], approved: [.media])
        await expectDenied(denied, "host.music.nowPlaying", userInitiated: false)
        let host = try host(permissions: ["nowPlaying"], approved: [.nowPlaying])
        await expectDenied(host, "host.music.nowPlaying", .object(["provider": .string("tidal")]), userInitiated: false)
        let nothing = try await host.handle(method: "host.music.nowPlaying", params: .null, userInitiated: false)
        XCTAssertEqual(nothing, .null)
        system.playing = NowPlaying(title: "Song", artist: "Band", album: "Album", duration: 200, position: 12, playing: true, artwork: nil)
        let reply = try await host.handle(method: "host.music.nowPlaying", params: .object(["provider": .string("appleMusic")]), userInitiated: false)
        XCTAssertEqual(reply["title"].string, "Song")
        XCTAssertEqual(reply["duration"].number, 200)
        XCTAssertEqual(reply["playing"].bool, true)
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

    func testAddressEnteredByUserIsAllowed() async throws {
        let files = try TestPlugin.files(code: "1", permissions: ["network"]) { manifest in
            manifest["settings"] = [["key": "url", "type": "text", "title": "Adresse", "host": true]]
        }
        let manifest = try PluginPackage.load(files: files, appVersion: "1.0").manifest
        var entered = ""
        let host = PluginHost(manifest: manifest, approved: [.network], settings: { ["url": .string(entered)] }, system: system)
        let fetch = JSONValue.object(["url": .string("http://192.168.1.20:8123/api/")])
        await expectDenied(host, "host.network.fetch", fetch, userInitiated: false)
        entered = "http://192.168.1.20:8123"
        let reply = try await host.handle(method: "host.network.fetch", params: fetch, userInitiated: false)
        XCTAssertEqual(reply["status"].number, 200)
        await expectDenied(host, "host.network.fetch", .object(["url": .string("http://192.168.1.21/")]))
        for forbidden in ["http://127.0.0.1:8123", "http://8.8.8.8"] {
            entered = forbidden
            await expectDenied(host, "host.network.fetch", .object(["url": .string(forbidden)]))
        }
    }

    func testAddressFieldMustNotHaveDefault() throws {
        let files = try TestPlugin.files(code: "1", permissions: ["network"]) { manifest in
            manifest["settings"] = [["key": "url", "type": "text", "title": "Adresse", "host": true, "default": "http://192.168.1.20"]]
        }
        XCTAssertThrowsError(try PluginPackage.load(files: files, appVersion: "1.0"))
    }
}
