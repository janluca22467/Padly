import Foundation

enum EditCommand: Equatable, Sendable {
    case update(buttonID: UUID, title: String, symbol: String, color: ButtonColor)
    case add(pageID: UUID, slot: Int)
    case move(buttonID: UUID, slot: Int)
    case duplicate(buttonID: UUID)
    case delete(buttonID: UUID)
    case pluginSettings(pluginID: String, values: [String: JSONValue])
}

enum ClientMessage: Equatable, Sendable {
    case auth(token: String)
    case ping
    case press(buttonID: UUID, requestID: String)
    case edit(EditCommand)

    private struct Raw: Decodable {
        var type: String
        var token: String?
        var buttonID: UUID?
        var pageID: UUID?
        var requestID: String?
        var op: String?
        var slot: Int?
        var title: String?
        var symbol: String?
        var color: ButtonColor?
        var pluginID: String?
        var values: [String: JSONValue]?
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
        case "edit":
            return .edit(try command(raw))
        default:
            throw Malformed()
        }
    }

    private static func command(_ raw: Raw) throws -> EditCommand {
        switch (raw.op, raw.buttonID, raw.pageID, raw.slot) {
        case ("update", let id?, _, _):
            guard let title = raw.title, let symbol = raw.symbol, let color = raw.color,
                  ConfigValidator.isValidTitle(title), ConfigValidator.isValidSymbol(symbol) else { throw Malformed() }
            return .update(buttonID: id, title: title, symbol: symbol, color: color)
        case ("add", _, let page?, let slot?):
            return .add(pageID: page, slot: slot)
        case ("move", let id?, _, let slot?):
            return .move(buttonID: id, slot: slot)
        case ("duplicate", let id?, _, _):
            return .duplicate(buttonID: id)
        case ("delete", let id?, _, _):
            return .delete(buttonID: id)
        case ("pluginSettings", _, _, _):
            guard let plugin = raw.pluginID, let values = raw.values, values.count <= 30 else { throw Malformed() }
            return .pluginSettings(pluginID: plugin, values: values)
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
    var hint: String?
}

struct PageState: Encodable, Equatable, Sendable {
    var id: UUID
    var name: String
    var columns: Int
    var rows: Int
    var buttons: [ButtonState]
}

struct StateMessage: Encodable, Equatable, Sendable {
    var type = "state"
    var deviceName: String
    var editingLocked: Bool
    var symbols: [String]
    var colors: [ColorState]
    var pages: [PageState]
    var plugins: [PluginSettingsState]
}

struct ColorState: Encodable, Equatable, Sendable {
    var id: String
    var title: String
    var hex: String
}

struct PluginSettingsState: Encodable, Equatable, Sendable {
    var id: String
    var name: String
    var fields: [PluginField]
    var values: [String: JSONValue]
}

struct LiveMessage: Encodable, Equatable, Sendable {
    var type = "live"
    var buttons: [String: LiveButton]
}

struct LiveButton: Encodable, Equatable, Sendable {
    var title: String
    var symbol: String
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
