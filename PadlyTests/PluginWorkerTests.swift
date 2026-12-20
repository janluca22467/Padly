import XCTest
@testable import Padly

@MainActor
final class PluginWorkerTests: XCTestCase {
    private var directory = URL.temporaryDirectory
    private let system = FakeSystem()
    private var manager: PluginManager!
    private var stores: [String: MemoryStorage] = [:]

    private let code = """
    padly.register({
      actions: {
        run() { padly.setState("run", { title: typeof padly.host.sendKey + " " + typeof padly.host.notify }); return { ok: true }; },
        say() { return padly.host.notify("Hallo", "Welt").then(() => ({ ok: true })); },
        fail() { throw new Error("Geht nicht"); },
        hang() { while (true) {} },
        globals() { return { ok: [typeof require, typeof process, typeof fetch, typeof XMLHttpRequest, typeof __request].every((t) => t === "undefined") }; }
      }
    });
    """

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "PadlyPlugins-\(UUID().uuidString)")
        var timing = PluginProcess.Timing()
        timing.invoke = .seconds(1)
        timing.ping = .seconds(2)
        timing.pingInterval = .milliseconds(200)
        timing.restartDelays = [.milliseconds(50)]
        timing.maximumCrashes = 3
        manager = PluginManager(
            directory: directory,
            executable: try XCTUnwrap(Bundle.main.executableURL),
            appVersion: "1.0",
            system: system,
            secrets: { id in
                if let store = self.stores[id] { return store }
                let store = MemoryStorage()
                self.stores[id] = store
                return store
            },
            timing: timing
        )
    }

    override func tearDown() async throws {
        manager.stopAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private func package() throws -> PluginPackage {
        let actions = ["run", "say", "fail", "hang", "globals"].map { ["id": $0, "title": $0, "symbol": "play.fill"] }
        let files = try TestPlugin.files(code: code, permissions: ["notifications"], actions: actions) { manifest in
            manifest["settings"] = [
                ["key": "token", "type": "text", "title": "Token", "secret": true],
                ["key": "name", "type": "text", "title": "Name"]
            ]
        }
        return try PluginPackage.load(files: files, appVersion: "1.0")
    }

    private func reference(_ action: String) -> PluginReference {
        PluginReference(pluginID: "de.example.test", actionID: action, parameters: [:])
    }

    private func wait(_ message: String, until condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail(message)
    }

    private func install() async throws -> PluginProcess {
        try manager.install(package())
        let process = try XCTUnwrap(manager.process("de.example.test"))
        try await wait("startet nicht") { process.status == .running }
        return process
    }

    func testActionsRunInSeparateProcessWithOnlyGrantedCalls() async throws {
        let process = try await install()
        XCTAssertNotEqual(process.processIdentifier, ProcessInfo.processInfo.processIdentifier)
        try await manager.invoke(reference("run"))
        try await wait("kein Zustand") { manager.liveState(for: reference("run"))?.title == "undefined function" }
        try await manager.invoke(reference("say"))
        try await manager.invoke(reference("globals"))
        XCTAssertEqual(system.notifications, ["Hallo\nWelt"])
        do {
            try await manager.invoke(reference("fail"))
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Geht nicht")
        }
    }

    func testPluginFillsListsAndKeepsStatePerKey() async throws {
        let script = """
        padly.register({ onStart() {
          padly.setOptions("device", [{ value: "light.a", title: "Küche" }]);
          padly.setState("run", { title: "alle" });
          padly.setState("run", { title: "Küche An", parameters: { device: "light.a" } });
        }, actions: { run() {} } });
        """
        let files = try TestPlugin.files(code: script, permissions: [], actions: [["id": "run", "title": "run", "symbol": "play.fill"]])
        try manager.install(PluginPackage.load(files: files, appVersion: "1.0"))
        var own = reference("run")
        own.parameters = ["device": .string("light.a")]
        try await wait("kein Zustand je Taste") { manager.liveState(for: own)?.title == "Küche An" }
        XCTAssertEqual(manager.liveState(for: reference("run"))?.title, "alle")
        XCTAssertEqual(manager.options["de.example.test"]?["device"]?.map(\.title), ["Küche"])
    }

    func testPluginShowsCoverAndProgress() async throws {
        let cover = ArtworkStore.shared.store(Data("bild".utf8))
        let script = """
        padly.register({ onStart() {
          padly.setState("run", { title: "Song", subtitle: "Band", image: "\(cover)", progress: { position: 30, duration: 200, playing: false } });
          padly.setState("other", { title: "Fremd", image: "\(String(repeating: "a", count: 64))", progress: { position: 5, duration: -1 } });
        }, actions: { run() {}, other() {} } });
        """
        let files = try TestPlugin.files(code: script, permissions: [], actions: [["id": "run", "title": "run", "symbol": "play.fill"], ["id": "other", "title": "other", "symbol": "play.fill"]])
        try manager.install(PluginPackage.load(files: files, appVersion: "1.0"))
        try await wait("kein Zustand") { manager.liveState(for: reference("other")) != nil && manager.liveState(for: reference("run")) != nil }
        let state = try XCTUnwrap(manager.liveState(for: reference("run")))
        XCTAssertEqual(state.subtitle, "Band")
        XCTAssertEqual(state.cover, cover)
        XCTAssertEqual(state.progress?.now(Date().addingTimeInterval(60)).position, 30)
        let other = try XCTUnwrap(manager.liveState(for: reference("other")))
        XCTAssertNil(other.cover)
        XCTAssertNil(other.progress)
        XCTAssertEqual(ArtworkStore.shared.data(cover), Data("bild".utf8))
    }

    func testWorkerRunsSandboxed() async throws {
        let process = try await install()
        typealias Check = @convention(c) (Int32, UnsafePointer<CChar>?, Int32) -> Int32
        let symbol = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check"))
        let check = unsafeBitCast(symbol, to: Check.self)
        XCTAssertEqual(check(try XCTUnwrap(process.processIdentifier), nil, 0), 1)
        XCTAssertEqual(check(ProcessInfo.processInfo.processIdentifier, nil, 0), 0)
    }

    func testCrashedWorkerIsRestarted() async throws {
        let process = try await install()
        let first = try XCTUnwrap(process.processIdentifier)
        kill(first, SIGKILL)
        try await wait("kein Neustart") { process.status == .running && process.processIdentifier != first }
        try await manager.invoke(reference("say"))
        XCTAssertEqual(process.startCount, 2)
    }

    func testHangingWorkerIsKilledAndRestarted() async throws {
        let process = try await install()
        let first = try XCTUnwrap(process.processIdentifier)
        do {
            try await manager.invoke(reference("hang"))
            XCTFail("Zeitlimit erwartet")
        } catch {}
        try await wait("kein Neustart") { process.status == .running && process.processIdentifier != first }
        try await manager.invoke(reference("say"))
    }

    func testRepeatedCrashesStopThePlugin() async throws {
        let process = try await install()
        for _ in 0..<3 {
            try await wait("läuft nicht") { process.status == .running }
            kill(try XCTUnwrap(process.processIdentifier), SIGKILL)
            try await wait("Absturz nicht erkannt") { process.status != .running }
        }
        guard case .failed = process.status else { return XCTFail("\(process.status)") }
        XCTAssertNotNil(manager.blockReason(for: reference("say")))
    }

    func testSecretsStayOutOfFiles() async throws {
        _ = try await install()
        try manager.updateSettings("de.example.test", ["token": .string("geheim-123"), "name": .string("A")])
        let stored = try String(contentsOf: directory.appending(path: "PluginData/de.example.test.json"), encoding: .utf8)
        XCTAssertFalse(stored.contains("geheim-123"))
        XCTAssertEqual(manager.settings("de.example.test")["token"], .string("geheim-123"))
    }

    func testTamperedInstallationIsNotStarted() async throws {
        _ = try await install()
        manager.stopAll()
        try Data("x".utf8).write(to: directory.appending(path: "Plugins/de.example.test/plugin.js"))
        let reloaded = PluginManager(directory: directory, executable: try XCTUnwrap(Bundle.main.executableURL), appVersion: "1.0", system: system, secrets: { _ in MemoryStorage() })
        XCTAssertNotNil(reloaded.plugins.first?.problem)
        XCTAssertNil(reloaded.plugins.first?.package)
    }
}
