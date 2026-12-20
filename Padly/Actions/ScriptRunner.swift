import Foundation

enum ScriptRunner {
    static func run(_ script: Script) async throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: script.path) else {
            throw ActionFailure(reason: "Die Datei von „\(script.name)“ fehlt.")
        }
        let process = Process()
        let arguments = Array(script.arguments.reversed().drop(while: \.isEmpty).reversed())
        if manager.isExecutableFile(atPath: script.path) {
            process.executableURL = URL(filePath: script.path)
            process.arguments = arguments
        } else {
            process.executableURL = URL(filePath: "/bin/zsh")
            process.arguments = [script.path] + arguments
        }
        process.currentDirectoryURL = URL(filePath: NSHomeDirectory())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let (exit, continuation) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = { finished in
            continuation.yield(finished.terminationStatus)
            continuation.finish()
        }
        do {
            try process.run()
        } catch {
            throw ActionFailure(reason: "„\(script.name)“ ließ sich nicht starten.")
        }
        let identifier = process.processIdentifier
        let timer = Task {
            try await Task.sleep(for: .seconds(script.timeoutSeconds))
            kill(identifier, SIGTERM)
            try await Task.sleep(for: .seconds(2))
            kill(identifier, SIGKILL)
            return true
        }
        var status: Int32 = -1
        let started = ContinuousClock.now
        for await value in exit { status = value }
        timer.cancel()
        if ContinuousClock.now - started >= .seconds(script.timeoutSeconds) {
            throw ActionFailure(reason: "„\(script.name)“ hat das Zeitlimit überschritten.")
        }
        guard status == 0 else {
            throw ActionFailure(reason: "„\(script.name)“ endete mit Fehler \(status).")
        }
    }
}
