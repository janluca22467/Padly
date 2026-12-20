import XCTest
@testable import Padly

@MainActor
final class PairingTests: XCTestCase {
    private var time = Date(timeIntervalSince1970: 1_000_000)
    private var codes = ["111111", "222222", "333333", "444444"]

    private func makeGate() -> PairingGate {
        let gate = PairingGate(now: { self.time }, makeCode: { self.codes.isEmpty ? "999999" : self.codes.removeFirst() })
        gate.open()
        return gate
    }

    func testClosedGateRejectsEvenTheRightCode() {
        let gate = PairingGate(now: { self.time }, makeCode: { "123456" })
        XCTAssertEqual(gate.attempt("123456", client: "a"), .closed)
        gate.open()
        XCTAssertEqual(gate.attempt("123456", client: "a"), .accepted)
        XCTAssertEqual(gate.attempt("123456", client: "b"), .closed)
        gate.open()
        time += PairingGate.window + 1
        XCTAssertEqual(gate.attempt("123456", client: "b"), .closed)
    }

    func testGlobalLockGrowsWithEachRound() {
        let gate = PairingGate(now: { self.time }, makeCode: { "123456" })
        for round in 0..<3 {
            gate.open()
            for index in 0..<10 { _ = gate.attempt("000000", client: "r\(round)c\(index)") }
            XCTAssertEqual(gate.attempt("123456", client: "fresh\(round)"), .locked(retryAfter: Int(60 * pow(2, Double(round)))))
            time += 60 * pow(2, Double(round)) + 1
        }
    }

    func testCorrectCodeIsAcceptedOnceAndRotates() {
        let gate = makeGate()
        let code = gate.code
        XCTAssertEqual(gate.attempt(code, client: "a"), .accepted)
        XCTAssertNotEqual(gate.code, code)
        XCTAssertEqual(gate.attempt(gate.code, client: "a"), .closed)
    }

    func testClientIsLockedAfterFiveFailuresEvenWithCorrectCode() {
        let gate = makeGate()
        for left in [4, 3, 2, 1] {
            XCTAssertEqual(gate.attempt("000000", client: "a"), .wrongCode(attemptsLeft: left))
        }
        XCTAssertEqual(gate.attempt("000000", client: "a"), .locked(retryAfter: 300))
        XCTAssertEqual(gate.attempt(gate.code, client: "a"), .locked(retryAfter: 300))
        time += 301
        gate.open()
        XCTAssertEqual(gate.attempt(gate.code, client: "a"), .accepted)
    }

    func testManyClientsRotateCodeAndLockEveryone() {
        let gate = makeGate()
        for index in 0..<10 {
            _ = gate.attempt("000000", client: "client\(index)")
        }
        XCTAssertEqual(gate.code, "333333")
        XCTAssertEqual(gate.attempt("333333", client: "fresh"), .locked(retryAfter: 60))
        time += 61
        XCTAssertEqual(gate.attempt("333333", client: "fresh"), .accepted)
    }

    func testRandomCodeHasSixDigits() {
        for _ in 0..<200 {
            let code = PairingGate.randomCode()
            XCTAssertEqual(code.count, 6)
            XCTAssertTrue(code.allSatisfy(\.isNumber))
        }
    }
}
