import XCTest
@testable import Padly

@MainActor
final class PairingTests: XCTestCase {
    private var time = Date(timeIntervalSince1970: 1_000_000)
    private var codes = ["111111", "222222", "333333", "444444"]

    private func makeGate() -> PairingGate {
        PairingGate(now: { self.time }, makeCode: { self.codes.removeFirst() })
    }

    func testCorrectCodeIsAcceptedOnceAndRotates() {
        let gate = makeGate()
        XCTAssertEqual(gate.attempt("111111", client: "a"), .accepted)
        XCTAssertEqual(gate.code, "222222")
        XCTAssertEqual(gate.attempt("111111", client: "a"), .wrongCode(attemptsLeft: 4))
    }

    func testClientIsLockedAfterFiveFailuresEvenWithCorrectCode() {
        let gate = makeGate()
        for left in [4, 3, 2, 1] {
            XCTAssertEqual(gate.attempt("000000", client: "a"), .wrongCode(attemptsLeft: left))
        }
        XCTAssertEqual(gate.attempt("000000", client: "a"), .locked(retryAfter: 300))
        XCTAssertEqual(gate.attempt("111111", client: "a"), .locked(retryAfter: 300))
        time += 301
        XCTAssertEqual(gate.attempt("111111", client: "a"), .accepted)
    }

    func testManyClientsRotateCodeAndLockEveryone() {
        let gate = makeGate()
        for index in 0..<10 {
            _ = gate.attempt("000000", client: "client\(index)")
        }
        XCTAssertEqual(gate.code, "222222")
        XCTAssertEqual(gate.attempt("222222", client: "fresh"), .locked(retryAfter: 60))
        time += 61
        XCTAssertEqual(gate.attempt("222222", client: "fresh"), .accepted)
    }

    func testRandomCodeHasSixDigits() {
        for _ in 0..<200 {
            let code = PairingGate.randomCode()
            XCTAssertEqual(code.count, 6)
            XCTAssertTrue(code.allSatisfy(\.isNumber))
        }
    }
}
