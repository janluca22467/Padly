import XCTest
@testable import Padly

final class ActionParserTests: XCTestCase {
    private func parse(_ json: String) throws -> ButtonAction {
        try ConfigValidator.decodeAction(Data(json.utf8))
    }

    func testParsesShortcut() throws {
        let action = try parse(#"{"type":"shortcut","shortcut":{"keyCode":1,"modifiers":["command","shift"],"label":"S"}}"#)
        XCTAssertEqual(action, .shortcut(Shortcut(keyCode: 1, modifiers: [.command, .shift], label: "S")))
        XCTAssertTrue(action.needsAccessibility)
    }

    func testRoundTripsEveryKind() throws {
        let actions: [ButtonAction] = [
            .none,
            .launchApp(AppReference(name: "Notizen", bundleIdentifier: "com.apple.Notes", path: "/System/Applications/Notes.app")),
            .system(.displaySleep),
            .script(UUID()),
            .sequence([SequenceStep(action: .system(.mute), delayMilliseconds: 200)])
        ]
        for action in actions {
            XCTAssertEqual(try ConfigValidator.decodeAction(JSONEncoder().encode(action)), action)
        }
    }

    func testRejectsUnknownAndUnsafeActions() {
        let samples = [
            #"{"type":"shell","command":"rm -rf /"}"#,
            #"{"type":"script","path":"/bin/sh"}"#,
            #"{"type":"shortcut","shortcut":{"keyCode":900,"modifiers":[],"label":"x"}}"#,
            #"{"type":"launchApp","app":{"name":"sh","bundleIdentifier":"","path":"/bin/sh"}}"#,
            #"{"type":"sequence","steps":[{"delayMilliseconds":0,"action":{"type":"sequence","steps":[]}}]}"#,
            #"{"type":"sequence","steps":[{"delayMilliseconds":60000,"action":{"type":"none"}}]}"#
        ]
        for sample in samples {
            XCTAssertThrowsError(try parse(sample), sample)
        }
    }

    func testClientMessagesAcceptNoActionData() throws {
        let id = UUID()
        let press = try ClientMessage.parse(Data(#"{"type":"press","buttonID":"\#(id)","requestID":"1","command":"whoami"}"#.utf8))
        XCTAssertEqual(press, .press(buttonID: id, requestID: "1"))
        XCTAssertThrowsError(try ClientMessage.parse(Data(#"{"type":"run","command":"whoami"}"#.utf8)))
        XCTAssertThrowsError(try ClientMessage.parse(Data(#"{"type":"edit","op":"setAction","buttonID":"\#(id)"}"#.utf8)))
        XCTAssertThrowsError(try ClientMessage.parse(Data("[]".utf8)))
    }
}
