import Foundation

enum ClientMessage: Equatable, Sendable {
    case auth(token: String)
    case ping
    case press(buttonID: UUID, requestID: String)

    private struct Raw: Decodable {
        var type: String
        var token: String?
        var buttonID: UUID?
        var requestID: String?
    }

    struct Malformed: Error {}

    static func parse(_ data: Data) throws -> ClientMessage {
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        switch raw.type {
        case "auth":
            guard let token = raw.token else { throw Malformed() }
            return .auth(token: token)
        case "ping":
            return .ping
        case "press":
            guard let id = raw.buttonID, let request = raw.requestID, request.count <= 64 else { throw Malformed() }
            return .press(buttonID: id, requestID: request)
        default:
            throw Malformed()
        }
    }

}

struct ButtonState: Encodable, Equatable, Sendable {
    var id: UUID
    var slot: Int
    var title: String
    var symbol: String
    var image: String?
    var color: String
    var textColor: String
    var hint: String?
    var status: String?
    var page: String?
    var subtitle: String?
    var cover: String?
    var progress: ProgressState?
}

struct ProgressState: Encodable, Equatable, Sendable {
    var position: Double
    var duration: Double
    var playing: Bool
}

struct PageState: Encodable, Equatable, Sendable {
    var id: UUID
    var name: String
    var columns: Int
    var rows: Int
    var fill: Bool
    var buttons: [ButtonState]
}

struct SoundState: Encodable, Equatable, Sendable {
    var name: String
    var volume: Double
}

struct StateMessage: Encodable, Equatable, Sendable {
    var type = "state"
    var deviceName: String
    var pages: [PageState]
    var sound: SoundState?
    var showTabs = true
}

struct LiveMessage: Encodable, Equatable, Sendable {
    var type = "live"
    var buttons: [String: LiveButton]
}

struct LiveButton: Encodable, Equatable, Sendable {
    var title: String
    var symbol: String
    var subtitle: String?
    var cover: String?
    var progress: ProgressState?
}

struct ResultMessage: Encodable, Equatable, Sendable {
    var type = "result"
    var requestID: String
    var buttonID: UUID?
    var ok: Bool
    var message: String?
}

struct SimpleMessage: Encodable, Equatable, Sendable {
    var type: String
    var message: String?
}
