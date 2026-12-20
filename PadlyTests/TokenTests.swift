import XCTest
@testable import Padly

@MainActor
final class TokenTests: XCTestCase {
    func testIssuedTokenAuthenticatesAndIsNotStoredInClearText() throws {
        let storage = MemoryStorage()
        let registry = TokenRegistry(storage: storage)
        let issued = try registry.issue(name: "iPhone")
        XCTAssertEqual(registry.authenticate(issued.token)?.id, issued.device.id)
        let stored = String(decoding: try XCTUnwrap(storage.read()), as: UTF8.self)
        XCTAssertFalse(stored.contains(issued.token))
    }

    func testTokensSurviveReload() throws {
        let storage = MemoryStorage()
        let issued = try TokenRegistry(storage: storage).issue(name: "iPad")
        XCTAssertNotNil(TokenRegistry(storage: storage).authenticate(issued.token))
    }

    func testRevokedAndUnknownTokensAreRejected() throws {
        let registry = TokenRegistry(storage: MemoryStorage())
        let issued = try registry.issue(name: "iPhone")
        XCTAssertNil(registry.authenticate(""))
        XCTAssertNil(registry.authenticate(issued.token + "x"))
        registry.revoke(issued.device.id)
        XCTAssertNil(registry.authenticate(issued.token))
        XCTAssertFalse(registry.isValid(issued.device.id))
    }

    func testTokensAreUniqueAndNamesAreCleaned() throws {
        let registry = TokenRegistry(storage: MemoryStorage())
        let first = try registry.issue(name: "   ")
        let second = try registry.issue(name: String(repeating: "a", count: 90))
        XCTAssertNotEqual(first.token, second.token)
        XCTAssertEqual(first.device.name, "Unbenanntes Gerät")
        XCTAssertEqual(second.device.name.count, 40)
    }
}
