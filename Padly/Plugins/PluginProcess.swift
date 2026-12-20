import Foundation

@MainActor
final class PluginProcess {
    struct Timing {
        var start: Duration = .seconds(5)
        var invoke: Duration = .seconds(10)
        var ping: Duration = .seconds(5)
        var pingInterval: Duration = .seconds(5)
        var restartDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10)]
        var maximumCrashes = 5
        var crashWindow: TimeInterval = 300
        var maximumMemoryBytes: UInt64 = 300_000_000
    }

    enum Status: Equatable {
        case stopped, starting, running, restarting
        case failed(String)
    }

    var onStatus: (Status) -> Void = { _ in }
    var onRequest: (String, JSONValue) async throws -> JSONValue = { _, _ in throw PluginError("Nicht verfügbar.") }
    var onNotification: (String, JSONValue) -> Void = { _, _ in }
    var initializeParams: () -> JSONValue = { .null }

    private(set) var status = Status.stopped {
        didSet { onStatus(status) }
    }
    private(set) var startCount = 0
    private(set) var activeInvocations = 0

    private let executable: URL
    private let timing: Timing
    private var process: Process?
    private var input: FileHandle?
    private var buffer = LineBuffer()
    private var nextID = 0
    private var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var crashes: [Date] = []
    private var supervisor: Task<Void, Never>?
    private var generation = 0

    var processIdentifier: Int32? { process?.processIdentifier }

    init(executable: URL, timing: Timing = Timing()) {
        self.executable = executable
        self.timing = timing
    }

    func start() {
        stop()
        crashes = []
        launch()
    }

    func stop() {
        supervisor?.cancel()
        supervisor = nil
        terminate()
        status = .stopped
    }

    func invoke(action: String, params: JSONValue) async throws -> JSONValue {
        guard status == .running else { throw PluginError("Das Plugin startet gerade oder ist angehalten.") }
        activeInvocations += 1
        defer { activeInvocations -= 1 }
        return try await call("invoke", params: .object(["action": .string(action), "params": params]), timeout: timing.invoke)
    }

    func notifySettings(_ settings: JSONValue) {
        guard status == .running else { return }
        Task { _ = try? await call("settingsChanged", params: .object(["settings": settings]), timeout: timing.ping) }
    }

    private func launch() {
        generation += 1
        let current = generation
        status = .starting
        startCount += 1
        buffer = LineBuffer()

        let process = Process()
        let inbound = Pipe()
        let outbound = Pipe()
        process.executableURL = executable
        process.arguments = [PluginWorker.argument]
        process.environment = [:]
        process.currentDirectoryURL = URL.temporaryDirectory
        process.standardInput = inbound
        process.standardOutput = outbound
        process.standardError = FileHandle.nullDevice
        outbound.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(data, generation: current) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.crashed(generation: current) }
            }
        }
        do {
            try process.run()
        } catch {
            status = .failed("Der Worker-Prozess ließ sich nicht starten.")
            return
        }
        self.process = process
        input = inbound.fileHandleForWriting

        supervisor?.cancel()
        supervisor = Task { [weak self] in await self?.supervise(generation: current) }
    }

    private func supervise(generation current: Int) async {
        do {
            _ = try await call("initialize", params: initializeParams(), timeout: timing.start)
            guard current == generation else { return }
            status = .running
            while !Task.isCancelled {
                try await Task.sleep(for: timing.pingInterval)
                if memoryFootprint() > timing.maximumMemoryBytes { return crashed(generation: current) }
                _ = try await call("ping", params: .null, timeout: timing.ping)
            }
        } catch is CancellationError {
        } catch {
            crashed(generation: current)
        }
    }

    private func memoryFootprint() -> UInt64 {
        guard let identifier = processIdentifier else { return 0 }
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(identifier, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? usage.ri_phys_footprint : 0
    }

    private func call(_ method: String, params: JSONValue, timeout: Duration) async throws -> JSONValue {
        guard let input else { throw PluginError("Der Worker läuft nicht.") }
        nextID += 1
        let id = nextID
        let current = generation
        let deadline = Task { [weak self] in
            try await Task.sleep(for: timeout)
            self?.expire(id, generation: current)
        }
        defer { deadline.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            do {
                try input.write(contentsOf: RPCMessage(id: id, method: method, params: params).line())
            } catch {
                waiting.removeValue(forKey: id)?.resume(throwing: PluginError("Der Worker antwortet nicht."))
            }
        }
    }

    private func expire(_ id: Int, generation current: Int) {
        guard let continuation = waiting.removeValue(forKey: id) else { return }
        continuation.resume(throwing: PluginError("Das Plugin hat nicht rechtzeitig geantwortet und wird neu gestartet."))
        crashed(generation: current)
    }

    private func receive(_ data: Data, generation current: Int) {
        guard current == generation, !data.isEmpty else { return }
        guard let lines = try? buffer.append(data) else { return crashed(generation: current) }
        for line in lines {
            guard let message = try? JSONDecoder().decode(RPCMessage.self, from: line) else { continue }
            handle(message, generation: current)
        }
    }

    private func handle(_ message: RPCMessage, generation current: Int) {
        guard let method = message.method else {
            guard let id = message.id, let continuation = waiting.removeValue(forKey: id) else { return }
            if let error = message.error {
                continuation.resume(throwing: PluginError(error.message))
            } else {
                continuation.resume(returning: message.result ?? .null)
            }
            return
        }
        let params = message.params ?? .null
        guard let id = message.id else {
            onNotification(method, params)
            return
        }
        Task {
            let reply: RPCMessage
            do {
                reply = RPCMessage(id: id, result: try await onRequest(method, params))
            } catch {
                reply = RPCMessage(id: id, error: RPCError(code: -32001, message: error.localizedDescription))
            }
            if current == generation { try? input?.write(contentsOf: reply.line()) }
        }
    }

    private func terminate() {
        generation += 1
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process = nil
        try? input?.close()
        input = nil
        let abandoned = waiting.values
        waiting = [:]
        abandoned.forEach { $0.resume(throwing: PluginError("Das Plugin wurde beendet.")) }
    }

    private func crashed(generation current: Int) {
        guard current == generation else { return }
        supervisor?.cancel()
        terminate()
        let now = Date()
        crashes = crashes.filter { now.timeIntervalSince($0) < timing.crashWindow } + [now]
        guard crashes.count < timing.maximumCrashes else {
            status = .failed("Das Plugin ist wiederholt abgestürzt und wurde angehalten.")
            return
        }
        status = .restarting
        let delay = timing.restartDelays[min(crashes.count, timing.restartDelays.count) - 1]
        let expected = generation
        supervisor = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.generation == expected else { return }
            self.launch()
        }
    }
}
