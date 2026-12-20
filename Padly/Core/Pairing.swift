import Foundation
import Observation

enum PairingOutcome: Equatable, Sendable {
    case accepted
    case wrongCode(attemptsLeft: Int)
    case locked(retryAfter: Int)
}

@MainActor
@Observable
final class PairingGate {
    static let attemptsPerClient = 5
    static let attemptsPerCode = 10
    static let clientLock: TimeInterval = 300
    static let globalLock: TimeInterval = 60

    private(set) var code: String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let makeCode: () -> String
    @ObservationIgnored private var failures: [String: Int] = [:]
    @ObservationIgnored private var lockedUntil: [String: Date] = [:]
    @ObservationIgnored private var failuresSinceRotation = 0
    @ObservationIgnored private var globallyLockedUntil = Date.distantPast

    init(now: @escaping () -> Date = Date.init, makeCode: @escaping () -> String = PairingGate.randomCode) {
        self.now = now
        self.makeCode = makeCode
        self.code = makeCode()
    }

    nonisolated static func randomCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String(format: "%06d", Int.random(in: 0...999_999, using: &generator))
    }

    func rotate() {
        code = makeCode()
        failuresSinceRotation = 0
    }

    func attempt(_ candidate: String, client: String) -> PairingOutcome {
        let time = now()
        let lock = max(lockedUntil[client] ?? .distantPast, globallyLockedUntil)
        if lock > time {
            return .locked(retryAfter: Int(lock.timeIntervalSince(time).rounded(.up)))
        }
        if constantTimeEquals(candidate, code) {
            failures[client] = nil
            rotate()
            return .accepted
        }
        failuresSinceRotation += 1
        let count = (failures[client] ?? 0) + 1
        failures[client] = count
        if failuresSinceRotation >= Self.attemptsPerCode {
            rotate()
            globallyLockedUntil = time.addingTimeInterval(Self.globalLock)
        }
        if count >= Self.attemptsPerClient {
            failures[client] = nil
            lockedUntil[client] = time.addingTimeInterval(Self.clientLock)
            return .locked(retryAfter: Int(Self.clientLock))
        }
        if globallyLockedUntil > time {
            return .locked(retryAfter: Int(Self.globalLock))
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
