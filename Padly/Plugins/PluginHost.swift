import Foundation
import UserNotifications

@MainActor
protocol PluginSystemAccess {
    var hasAccessibility: Bool { get }
    func perform(_ action: ButtonAction) async throws
    func runScript(path: String) async throws
    func openApp(bundleIdentifier: String) async throws
    func fetch(_ request: URLRequest, allowedHosts: Set<String>) async throws -> (status: Int, body: String)
    func notify(title: String, body: String) async throws
    func nowPlaying(_ provider: MusicProvider) async throws -> NowPlaying?
}

@MainActor
struct PluginHost {
    static let callsPerWindow = 30

    let manifest: PluginManifest
    let approved: Set<PluginPermission>
    let settings: () -> [String: JSONValue]
    let system: PluginSystemAccess

    static func permission(for method: String) -> PluginPermission? {
        switch method {
        case "host.keyboard.send": .keyboard
        case "host.media": .media
        case "host.app.open": .apps
        case "host.shell.run": .shell
        case "host.network.fetch": .network
        case "host.notify": .notifications
        case "host.music.nowPlaying": .nowPlaying
        default: nil
        }
    }

    func handle(method: String, params: JSONValue, userInitiated: Bool) async throws -> JSONValue {
        guard let permission = Self.permission(for: method) else { throw PluginError("Unbekannte Methode.") }
        guard approved.contains(permission), manifest.permissions.contains(permission) else {
            throw PluginError("Für \(method) fehlt die Berechtigung „\(permission.rawValue)“.")
        }
        if [.keyboard, .media, .apps, .shell].contains(permission) && !userInitiated {
            throw PluginError("\(method) ist nur während eines Tastendrucks erlaubt.")
        }
        switch permission {
        case .keyboard:
            guard let code = params["keyCode"].number, (0...127).contains(code) else { throw PluginError("Ungültiger Tastencode.") }
            let modifiers = (params["modifiers"].array ?? []).compactMap { $0.string.flatMap(KeyModifier.init(rawValue:)) }
            try await system.perform(.shortcut(Shortcut(keyCode: Int(code), modifiers: modifiers, label: "")))
        case .media:
            guard let command = params["command"].string.flatMap(SystemCommand.init(rawValue:)),
                  command != .lockScreen, command != .displaySleep else { throw PluginError("Unbekannter Medienbefehl.") }
            try await system.perform(.system(command))
        case .apps:
            guard let identifier = params["bundleIdentifier"].string else { throw PluginError("Bundle-ID fehlt.") }
            try await system.openApp(bundleIdentifier: identifier)
        case .shell:
            guard let key = params["setting"].string,
                  manifest.settings?.contains(where: { $0.key == key && $0.type == .file }) == true,
                  let path = settings()[key]?.string, !path.isEmpty else {
                throw PluginError("Für diese Einstellung wurde am Mac keine Datei gewählt.")
            }
            try await system.runScript(path: path)
        case .network:
            let allowedHosts = manifest.allowedHosts(settings: settings())
            let (status, body) = try await system.fetch(try request(params, allowedHosts: allowedHosts), allowedHosts: allowedHosts)
            return .object(["status": .number(Double(status)), "body": .string(body)])
        case .notifications:
            let heading = params["title"].string.map { String($0.prefix(100)) }
            let text = [heading, params["body"].string.map { String($0.prefix(300)) }].compactMap { $0 }.joined(separator: "\n")
            try await system.notify(title: manifest.name, body: text)
        case .nowPlaying:
            guard let provider = MusicProvider(rawValue: params["provider"].string ?? MusicProvider.appleMusic.rawValue) else {
                throw PluginError("Diesen Musikanbieter kennt Padly nicht.")
            }
            return try await system.nowPlaying(provider)?.json ?? .null
        }
        return .bool(true)
    }

    private func request(_ params: JSONValue, allowedHosts: Set<String>) throws -> URLRequest {
        guard let text = params["url"].string, let url = URL(string: text), Self.isWeb(url),
              let host = url.host()?.lowercased(), allowedHosts.contains(host), url.user() == nil else {
            throw PluginError("Diese Adresse ist nicht freigegeben.")
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        let method = params["method"].string ?? "GET"
        guard ["GET", "POST", "PUT", "DELETE", "PATCH"].contains(method) else { throw PluginError("Unbekannte HTTP-Methode.") }
        request.httpMethod = method
        for (name, value) in params["headers"].object ?? [:] {
            guard let value = value.string, !["host", "cookie"].contains(name.lowercased()) else { continue }
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = params["body"].string.map { Data($0.utf8) }
        return request
    }

    nonisolated static func isWeb(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme)
    }
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    let allowedHosts: Set<String>

    init(allowedHosts: Set<String>) {
        self.allowedHosts = allowedHosts
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let downgraded = task.originalRequest?.url?.scheme == "https" && request.url?.scheme != "https"
        let host = request.url?.host()?.lowercased() ?? ""
        let allowed = !downgraded && request.url.map(PluginHost.isWeb) == true && allowedHosts.contains(host) && (try? NetworkPolicy.checkTarget(host)) != nil
        completionHandler(allowed ? request : nil)
    }
}

@MainActor
struct MacSystemAccess: PluginSystemAccess {
    let runner = ActionRunner()

    var hasAccessibility: Bool { runner.hasAccessibility }

    func perform(_ action: ButtonAction) async throws {
        try await runner.perform(action, scripts: [])
    }

    func runScript(path: String) async throws {
        try await ScriptRunner.run(Script(name: URL(filePath: path).lastPathComponent, path: path, arguments: [], timeoutSeconds: 8))
    }

    func nowPlaying(_ provider: MusicProvider) async throws -> NowPlaying? {
        try await NowPlayingReader.shared.read(provider)
    }

    func openApp(bundleIdentifier: String) async throws {
        try await runner.perform(.launchApp(AppReference(name: bundleIdentifier, bundleIdentifier: bundleIdentifier, path: "/nicht-vorhanden.app")), scripts: [])
    }

    func fetch(_ request: URLRequest, allowedHosts: Set<String>) async throws -> (status: Int, body: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration, delegate: RedirectGuard(allowedHosts: allowedHosts), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        if let host = request.url?.host() {
            let target = host.lowercased()
            try await Task.detached { try NetworkPolicy.checkTarget(target) }.value
        }
        let (bytes, response) = try await session.bytes(for: request)
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > 262_144 { throw PluginError("Die Antwort ist zu groß.") }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
    }

    func notify(title: String, body: String) async throws {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            throw PluginError("Erlaube am Mac Mitteilungen für Padly und drücke erneut.")
        case .denied:
            throw PluginError("Mitteilungen sind am Mac für Padly ausgeschaltet.")
        default:
            break
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
