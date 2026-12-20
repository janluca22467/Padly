import XCTest
@testable import Padly

@MainActor
private final class FakePerformer: ActionPerforming {
    var hasAccessibility = true
    var performed: [ButtonAction] = []

    func perform(_ action: ButtonAction, scripts: [Script]) async throws {
        performed.append(action)
    }
}

@MainActor
final class ServerTests: XCTestCase {
    private var directory = URL.temporaryDirectory
    private var locked = false
    private var performer = FakePerformer()
    private var service: DeckService!
    private var server: WebServer!

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "PadlyServer-\(UUID().uuidString)")
        locked = false
        performer = FakePerformer()
        service = DeckService(
            store: ConfigStore(directory: directory),
            registry: TokenRegistry(storage: MemoryStorage()),
            gate: PairingGate(makeCode: { "123456" }),
            performer: performer,
            isEditingLocked: { self.locked }
        )
        let router = Router(service: service, asset: { Data($0.utf8) }, symbol: { _ in Data() })
        server = WebServer(service: service, router: router)
    }

    override func tearDown() async throws {
        server.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    private func start() async throws -> UInt16 {
        server.start(port: UInt16.random(in: 40_000...60_000))
        for _ in 0..<200 {
            if case .running(let port) = server.status { return port }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw XCTSkip("Server nicht bereit")
    }

    private func pair(port: UInt16, code: String, origin: String? = nil) async throws -> (Int, [String: String]) {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/api/pair")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
        request.httpBody = try JSONEncoder().encode(["code": code, "name": "Test"])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = try XCTUnwrap(response as? HTTPURLResponse).statusCode
        return (status, (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:])
    }

    private func receive(_ task: URLSessionWebSocketTask) async throws -> [String: Any] {
        guard case .string(let text) = try await task.receive() else { return [:] }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func socket(port: UInt16) throws -> URLSessionWebSocketTask {
        let task = URLSession.shared.webSocketTask(with: try XCTUnwrap(URL(string: "ws://127.0.0.1:\(port)/ws")))
        task.maximumMessageSize = 8_000_000
        task.resume()
        return task
    }

    func testPairPressAndRevokeOverTheNetwork() async throws {
        let port = try await start()
        let wrong = try await pair(port: port, code: "000000")
        XCTAssertEqual(wrong.0, 401)
        let foreign = try await pair(port: port, code: "123456", origin: "http://example.com")
        XCTAssertEqual(foreign.0, 403)
        let accepted = try await pair(port: port, code: "123456")
        XCTAssertEqual(accepted.0, 200)
        let token = try XCTUnwrap(accepted.1["token"])

        let task = try socket(port: port)
        try await task.send(.string(#"{"type":"auth","token":"\#(token)"}"#))
        let state = try await receive(task)
        XCTAssertEqual(state["type"] as? String, "state")

        let button = service.store.config.pages[0].buttons[0]
        try await task.send(.string(#"{"type":"press","buttonID":"\#(button.id)","requestID":"r1"}"#))
        let result = try await receive(task)
        XCTAssertEqual(result["ok"] as? Bool, true)
        XCTAssertEqual(performer.performed, [button.action])

        service.registry.revoke(try XCTUnwrap(service.registry.devices.first).id)
        try await task.send(.string(#"{"type":"press","buttonID":"\#(button.id)","requestID":"r2"}"#))
        let rejected = try await receive(task)
        XCTAssertEqual(rejected["type"] as? String, "unauthorized")
        XCTAssertEqual(performer.performed.count, 1)
    }

    func testNothingRunsWithoutValidToken() async throws {
        let port = try await start()
        let button = service.store.config.pages[0].buttons[0]
        for first in [#"{"type":"press","buttonID":"\#(button.id)","requestID":"r"}"#, #"{"type":"auth","token":"falsch"}"#] {
            let task = try socket(port: port)
            try await task.send(.string(first))
            let reply = try await receive(task)
            XCTAssertEqual(reply["type"] as? String, "unauthorized")
        }
        XCTAssertTrue(performer.performed.isEmpty)
    }

    func testMissingPermissionAndEditLock() async throws {
        performer.hasAccessibility = false
        let button = service.store.config.pages[0].buttons[0]
        let result = await service.press(buttonID: button.id, requestID: "r")
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.message, DeckService.accessibilityHint)
        XCTAssertTrue(performer.performed.isEmpty)

        locked = true
        XCTAssertThrowsError(try service.edit(.delete(buttonID: button.id)))
        locked = false
        XCTAssertNoThrow(try service.edit(.delete(buttonID: button.id)))
    }

    func testNetworkPolicy() {
        for address in ["10.0.0.1", "172.16.0.1", "172.31.255.254", "192.168.1.74", "127.0.0.1"] {
            XCTAssertTrue(NetworkPolicy.isAllowed(hostHeader: address + ":8787"), address)
        }
        for address in ["8.8.8.8", "172.32.0.1", "100.64.0.1", "169.254.1.1", "example.com", "192.168.1.1.example.com"] {
            XCTAssertFalse(NetworkPolicy.isAllowed(hostHeader: address), address)
        }
        XCTAssertTrue(NetworkPolicy.isAllowed(address: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 192, 168, 0, 2]))
        XCTAssertFalse(NetworkPolicy.isAllowed(address: [0x2a, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]))
    }

    func testScriptTimeoutAndExitStatus() async throws {
        try await ScriptRunner.run(Script(name: "ok", path: "/usr/bin/true", arguments: [], timeoutSeconds: 5))
        for script in [Script(name: "fehler", path: "/usr/bin/false", arguments: [], timeoutSeconds: 5), Script(name: "lang", path: "/bin/sleep", arguments: ["30"], timeoutSeconds: 1)] {
            do {
                try await ScriptRunner.run(script)
                XCTFail(script.name)
            } catch {
                XCTAssertTrue(error is ActionFailure)
            }
        }
    }
}
