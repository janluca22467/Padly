import XCTest
@testable import Padly

@MainActor
final class FakeSystem: PluginSystemAccess {
    var hasAccessibility = true
    var performed: [ButtonAction] = []
    var notifications: [String] = []
    var scripts: [String] = []

    func perform(_ action: ButtonAction) async throws { performed.append(action) }
    func runScript(path: String) async throws { scripts.append(path) }
    func openApp(bundleIdentifier: String) async throws {}
    func fetch(_ request: URLRequest, allowedHosts: Set<String>) async throws -> (status: Int, body: String) { (200, "ok") }
    func notify(title: String, body: String) async throws { notifications.append(body) }
    var playing: NowPlaying?
    func nowPlaying(_ provider: MusicProvider) async throws -> NowPlaying? { playing }
}

enum TestPlugin {
    static func files(code: String, permissions: [String] = [], actions: [[String: Any]] = [["id": "run", "title": "Los", "symbol": "play.fill"]], change: (inout [String: Any]) -> Void = { _ in }) throws -> [String: Data] {
        let content = Data(code.utf8)
        var manifest: [String: Any] = [
            "id": "de.example.test",
            "name": "Test",
            "version": "1.0.0",
            "minAppVersion": "1.0",
            "main": "plugin.js",
            "permissions": permissions,
            "actions": actions,
            "files": ["plugin.js": PluginPackage.sha256(content)]
        ]
        change(&manifest)
        return ["plugin.js": content, "manifest.json": try JSONSerialization.data(withJSONObject: manifest)]
    }

    static func zip(_ files: [String: Data]) -> Data {
        var body = Data()
        var directory = Data()
        func append(_ data: inout Data, _ value: Int, _ bytes: Int) {
            for index in 0..<bytes { data.append(UInt8((value >> (8 * index)) & 0xff)) }
        }
        for (name, content) in files {
            let offset = body.count
            let title = Data(name.utf8)
            append(&body, 0x04034b50, 4)
            append(&body, 20, 2)
            for _ in 0..<4 { append(&body, 0, 2) }
            append(&body, 0, 4)
            append(&body, content.count, 4)
            append(&body, content.count, 4)
            append(&body, title.count, 2)
            append(&body, 0, 2)
            body.append(title)
            body.append(content)

            append(&directory, 0x02014b50, 4)
            append(&directory, 20, 2)
            append(&directory, 20, 2)
            for _ in 0..<4 { append(&directory, 0, 2) }
            append(&directory, 0, 4)
            append(&directory, content.count, 4)
            append(&directory, content.count, 4)
            append(&directory, title.count, 2)
            for _ in 0..<4 { append(&directory, 0, 2) }
            append(&directory, 0, 4)
            append(&directory, offset, 4)
            directory.append(title)
        }
        var result = body
        result.append(directory)
        append(&result, 0x06054b50, 4)
        append(&result, 0, 4)
        append(&result, files.count, 2)
        append(&result, files.count, 2)
        append(&result, directory.count, 4)
        append(&result, body.count, 4)
        append(&result, 0, 2)
        return result
    }
}
