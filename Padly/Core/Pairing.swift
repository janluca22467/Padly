import Foundation
import Observation

enum PairingOutcome: Equatable, Sendable {
    case accepted
    case wrongCode(attemptsLeft: Int)
    case locked(retryAfter: Int)
    case closed
}

@MainActor
@Observable
final class PairingGate {
    static let attemptsPerClient = 5
    static let attemptsPerCode = 10
    static let clientLock: TimeInterval = 300
    static let globalLock: TimeInterval = 60
    static let maximumGlobalLock: TimeInterval = 3600
    static let window: TimeInterval = 180

    private(set) var code: String
    private(set) var openUntil = Date.distantPast
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let makeCode: () -> String
    @ObservationIgnored private var failures: [String: Int] = [:]
    @ObservationIgnored private var lockedUntil: [String: Date] = [:]
    @ObservationIgnored private var failuresSinceRotation = 0
    @ObservationIgnored private var globallyLockedUntil = Date.distantPast
    @ObservationIgnored private var globalLocks = 0

    init(now: @escaping () -> Date = Date.init, makeCode: @escaping () -> String = PairingGate.randomCode) {
        self.now = now
        self.makeCode = makeCode
        self.code = makeCode()
    }

    nonisolated static func randomCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String(format: "%06d", Int.random(in: 0...999_999, using: &generator))
    }

    func isOpen(at time: Date? = nil) -> Bool {
        openUntil > (time ?? now())
    }

    func open() {
        rotate()
        openUntil = now().addingTimeInterval(Self.window)
    }

    func close() {
        openUntil = .distantPast
        rotate()
    }

    func rotate() {
        code = makeCode()
        failuresSinceRotation = 0
    }

    func attempt(_ candidate: String, client: String) -> PairingOutcome {
        let time = now()
        guard isOpen(at: time) else { return .closed }
        let lock = max(lockedUntil[client] ?? .distantPast, globallyLockedUntil)
        if lock > time {
            return .locked(retryAfter: Int(lock.timeIntervalSince(time).rounded(.up)))
        }
        if constantTimeEquals(candidate, code) {
            failures[client] = nil
            globalLocks = 0
            close()
            return .accepted
        }
        failuresSinceRotation += 1
        let count = (failures[client] ?? 0) + 1
        failures[client] = count
        if failuresSinceRotation >= Self.attemptsPerCode {
            rotate()
            globallyLockedUntil = time.addingTimeInterval(min(Self.globalLock * pow(2, Double(globalLocks)), Self.maximumGlobalLock))
            globalLocks += 1
        }
        if count >= Self.attemptsPerClient {
            failures[client] = nil
            lockedUntil[client] = time.addingTimeInterval(Self.clientLock)
            return .locked(retryAfter: Int(Self.clientLock))
        }
        if globallyLockedUntil > time {
            return .locked(retryAfter: Int(globallyLockedUntil.timeIntervalSince(time).rounded(.up)))
        }
        return .wrongCode(attemptsLeft: Self.attemptsPerClient - count)
    }

    private func constantTimeEquals(_ left: String, _ right: String) -> Bool {
        let a = Array(left.utf8)
        let b = Array(right.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
