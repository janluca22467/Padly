import Foundation

struct ButtonColor: Equatable, Hashable, Sendable, Codable {
    let rawValue: String
    let hex: UInt32

    private init(_ name: String, _ hex: UInt32) {
        rawValue = name
        self.hex = hex
    }

    init(custom hex: UInt32) {
        let value = hex & 0xffffff
        self.init(String(format: "#%06x", value), value)
    }

    init?(rawValue: String) {
        if let preset = Self.presets.first(where: { $0.color.rawValue == rawValue })?.color {
            self = preset
        } else if rawValue.count == 7, rawValue.hasPrefix("#"), let value = UInt32(rawValue.dropFirst(), radix: 16) {
            self.init(custom: value)
        } else {
            return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let color = ButtonColor(rawValue: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unbekannte Farbe")
        }
        self = color
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static let graphite = ButtonColor("graphite", 0x34363A)
    static let slate = ButtonColor("slate", 0x46525E)
    static let petrol = ButtonColor("petrol", 0x1C5661)
    static let pine = ButtonColor("pine", 0x285A41)
    static let olive = ButtonColor("olive", 0x555A24)
    static let bronze = ButtonColor("bronze", 0x77531A)
    static let brick = ButtonColor("brick", 0x8F3A27)
    static let berry = ButtonColor("berry", 0x7C2C55)

    static let presets: [(color: ButtonColor, title: String)] = [
        (.graphite, "Graphit"), (.slate, "Schiefer"), (.petrol, "Petrol"), (.pine, "Tanne"),
        (.olive, "Olive"), (.bronze, "Bronze"), (.brick, "Ziegel"), (.berry, "Beere")
    ]

    var isPreset: Bool { Self.presets.contains { $0.color == self } }

    var luminance: Double {
        let channels = [16, 8, 0].map { shift -> Double in
            let value = Double((hex >> shift) & 0xff) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    var textHex: UInt32 { luminance > 0.19 ? 0x111214 : 0xF4F4F2 }
    var css: String { String(format: "#%06x", hex) }
    var textCSS: String { String(format: "#%06x", textHex) }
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
    case page(PageTarget)

    var needsAccessibility: Bool {
        switch self {
        case .shortcut: true
        case .system(let command): command != .displaySleep
        case .sequence(let steps): steps.contains { $0.action.needsAccessibility }
        case .none, .launchApp, .script, .plugin, .page: false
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
        case type, shortcut, app, command, scriptID, steps, plugin, page
    }

    private enum Kind: String, Codable {
        case none, shortcut, launchApp, system, script, sequence, plugin, page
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
        case .page: self = .page(try container.decode(PageTarget.self, forKey: .page))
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
        case .page(let target):
            try container.encode(Kind.page, forKey: .type)
            try container.encode(target, forKey: .page)
        }
    }
}

enum PageTarget: Hashable, Sendable {
    case next
    case previous
    case page(UUID)

    var value: String {
        switch self {
        case .next: "next"
        case .previous: "previous"
        case .page(let id): id.uuidString
        }
    }

    init?(value: String) {
        switch value {
        case "next": self = .next
        case "previous": self = .previous
        default:
            guard let id = UUID(uuidString: value) else { return nil }
            self = .page(id)
        }
    }
}

extension PageTarget: Codable {
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let target = PageTarget(value: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unbekanntes Seitenziel"))
        }
        self = target
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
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
    var statusText: String?
}

struct DeckPage: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var columns: Int
    var rows: Int
    var buttons: [DeckButton]
    var fill: Bool?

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
    var showStatus: Bool?
    var sound: SoundSettings?
    var showTabs: Bool?
}

enum ClickSound: String, Codable, CaseIterable, Identifiable, Sendable {
    case click, tick, pop, clack, glass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .click: "Mechanische Tastatur"
        case .tick: "Laptop-Tastatur"
        case .pop: "Gedämpfte Taste"
        case .clack: "Lichtschalter"
        case .glass: "Kugelschreiber"
        }
    }
}

struct SoundSettings: Codable, Equatable, Sendable {
    var enabled = false
    var sound = ClickSound.click
    var volume = 0.6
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
