import Foundation

enum ButtonColor: String, Codable, CaseIterable, Sendable {
    case graphite, slate, petrol, pine, olive, bronze, brick, berry

    var hex: UInt32 {
        switch self {
        case .graphite: 0x34363A
        case .slate: 0x46525E
        case .petrol: 0x1C5661
        case .pine: 0x285A41
        case .olive: 0x555A24
        case .bronze: 0x77531A
        case .brick: 0x8F3A27
        case .berry: 0x7C2C55
        }
    }

    var title: String {
        switch self {
        case .graphite: "Graphit"
        case .slate: "Schiefer"
        case .petrol: "Petrol"
        case .pine: "Tanne"
        case .olive: "Olive"
        case .bronze: "Bronze"
        case .brick: "Ziegel"
        case .berry: "Beere"
        }
    }
}

enum KeyModifier: String, Codable, CaseIterable, Sendable {
    case control, option, shift, command

    var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }
}

struct Shortcut: Codable, Equatable, Sendable {
    var keyCode: Int
    var modifiers: [KeyModifier]
    var label: String

    var display: String {
        KeyModifier.allCases.filter(modifiers.contains).map(\.symbol).joined() + label
    }
}

struct AppReference: Codable, Equatable, Sendable {
    var name: String
    var bundleIdentifier: String
    var path: String
}

enum SystemCommand: String, Codable, CaseIterable, Sendable {
    case volumeUp, volumeDown, mute, playPause, nextTrack, previousTrack, lockScreen, displaySleep

    var title: String {
        switch self {
        case .volumeUp: "Lauter"
        case .volumeDown: "Leiser"
        case .mute: "Stumm"
        case .playPause: "Wiedergabe/Pause"
        case .nextTrack: "Nächster Titel"
        case .previousTrack: "Vorheriger Titel"
        case .lockScreen: "Bildschirm sperren"
        case .displaySleep: "Bildschirm aus"
        }
    }
}

struct SequenceStep: Codable, Equatable, Sendable {
    var action: ButtonAction
    var delayMilliseconds: Int
}

struct PluginReference: Codable, Equatable, Sendable {
    var pluginID: String
    var actionID: String
    var parameters: [String: JSONValue]
}

indirect enum ButtonAction: Equatable, Sendable {
    case none
    case shortcut(Shortcut)
    case launchApp(AppReference)
    case system(SystemCommand)
    case script(UUID)
    case sequence([SequenceStep])
    case plugin(PluginReference)

    var needsAccessibility: Bool {
        switch self {
        case .shortcut: true
        case .system(let command): command != .displaySleep
        case .sequence(let steps): steps.contains { $0.action.needsAccessibility }
        case .none, .launchApp, .script, .plugin: false
        }
    }

    var pluginReferences: [PluginReference] {
        switch self {
        case .plugin(let reference): [reference]
        case .sequence(let steps): steps.flatMap(\.action.pluginReferences)
        default: []
        }
    }

    var referencedScripts: [UUID] {
        switch self {
        case .script(let id): [id]
        case .sequence(let steps): steps.flatMap(\.action.referencedScripts)
        default: []
        }
    }
}

extension ButtonAction: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, shortcut, app, command, scriptID, steps, plugin
    }

    private enum Kind: String, Codable {
        case none, shortcut, launchApp, system, script, sequence, plugin
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .none: self = .none
        case .shortcut: self = .shortcut(try container.decode(Shortcut.self, forKey: .shortcut))
        case .launchApp: self = .launchApp(try container.decode(AppReference.self, forKey: .app))
        case .system: self = .system(try container.decode(SystemCommand.self, forKey: .command))
        case .script: self = .script(try container.decode(UUID.self, forKey: .scriptID))
        case .sequence: self = .sequence(try container.decode([SequenceStep].self, forKey: .steps))
        case .plugin: self = .plugin(try container.decode(PluginReference.self, forKey: .plugin))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode(Kind.none, forKey: .type)
        case .shortcut(let shortcut):
            try container.encode(Kind.shortcut, forKey: .type)
            try container.encode(shortcut, forKey: .shortcut)
        case .launchApp(let app):
            try container.encode(Kind.launchApp, forKey: .type)
            try container.encode(app, forKey: .app)
        case .system(let command):
            try container.encode(Kind.system, forKey: .type)
            try container.encode(command, forKey: .command)
        case .script(let id):
            try container.encode(Kind.script, forKey: .type)
            try container.encode(id, forKey: .scriptID)
        case .sequence(let steps):
            try container.encode(Kind.sequence, forKey: .type)
            try container.encode(steps, forKey: .steps)
        case .plugin(let reference):
            try container.encode(Kind.plugin, forKey: .type)
            try container.encode(reference, forKey: .plugin)
        }
    }
}

struct DeckButton: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var slot: Int
    var title: String
    var symbol: String
    var imageData: Data?
    var color: ButtonColor
    var action: ButtonAction
}

struct DeckPage: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var columns: Int
    var rows: Int
    var buttons: [DeckButton]

    var capacity: Int { columns * rows }

    func button(at slot: Int) -> DeckButton? {
        buttons.first { $0.slot == slot }
    }

    var firstFreeSlot: Int? {
        let used = Set(buttons.map(\.slot))
        return (0..<capacity).first { !used.contains($0) }
    }
}

struct Script: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    var arguments: [String]
    var timeoutSeconds: Int
}

struct DeckConfig: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = DeckConfig.currentVersion
    var pages: [DeckPage]
    var scripts: [Script]
}

struct GridPreset: Hashable, Identifiable, Sendable {
    let columns: Int
    let rows: Int

    var id: String { "\(columns)x\(rows)" }
    var title: String { "\(columns) × \(rows)" }

    static let all = [
        GridPreset(columns: 3, rows: 2),
        GridPreset(columns: 4, rows: 3),
        GridPreset(columns: 5, rows: 4),
        GridPreset(columns: 6, rows: 4)
    ]
}

enum SymbolCatalog {
    static let names = [
        "playpause.fill", "forward.fill", "backward.fill", "speaker.wave.3.fill", "speaker.wave.1.fill",
        "speaker.slash.fill", "mic.fill", "mic.slash.fill", "video.fill", "video.slash.fill",
        "lock.fill", "moon.fill", "display", "power", "keyboard",
        "terminal", "hammer.fill", "chevron.left.forwardslash.chevron.right", "ladybug.fill", "play.fill",
        "stop.fill", "arrow.clockwise", "square.and.arrow.down", "magnifyingglass", "doc.on.doc",
        "doc.on.clipboard", "scissors", "arrow.uturn.backward", "arrow.left", "arrow.right",
        "arrow.up", "arrow.down", "house.fill", "globe", "envelope.fill",
        "message.fill", "calendar", "folder.fill", "music.note", "photo",
        "camera.fill", "gearshape.fill", "star.fill", "bolt.fill", "lightbulb.fill",
        "timer", "xmark", "rectangle.fill", "plus", "square.grid.2x2"
    ]
}
