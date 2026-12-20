import Foundation

enum ConfigError: Error, Equatable, LocalizedError {
    case unreadable
    case unsupportedVersion(Int)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: "Die Datei ist keine gültige Padly-Konfiguration."
        case .unsupportedVersion(let version): "Die Konfigurationsversion \(version) wird nicht unterstützt."
        case .invalid(let reason): reason
        }
    }
}

enum ConfigValidator {
    static let maximumFileBytes = 8_000_000
    static let maximumImageBytes = 200_000
    static let maximumTitleLength = 40
    static let maximumSteps = 20
    static let maximumDelayMilliseconds = 10_000

    static func decode(_ data: Data) throws -> DeckConfig {
        guard data.count <= maximumFileBytes else { throw ConfigError.invalid("Die Datei ist zu groß.") }
        let config: DeckConfig
        do {
            config = try JSONDecoder().decode(DeckConfig.self, from: data)
        } catch {
            throw ConfigError.unreadable
        }
        try validate(config)
        return config
    }

    static func decodeAction(_ data: Data) throws -> ButtonAction {
        let action: ButtonAction
        do {
            action = try JSONDecoder().decode(ButtonAction.self, from: data)
        } catch {
            throw ConfigError.unreadable
        }
        try validate(action, insideSequence: false)
        return action
    }

    static func validate(_ config: DeckConfig) throws {
        guard config.version == DeckConfig.currentVersion else { throw ConfigError.unsupportedVersion(config.version) }
        try require((1...20).contains(config.pages.count), "Es sind 1 bis 20 Seiten erlaubt.")
        try require(config.scripts.count <= 100, "Es sind höchstens 100 Skripte erlaubt.")
        try require(Set(config.pages.map(\.id)).count == config.pages.count, "Seiten-IDs sind doppelt.")
        try require(Set(config.scripts.map(\.id)).count == config.scripts.count, "Skript-IDs sind doppelt.")
        let buttonIDs = config.pages.flatMap(\.buttons).map(\.id)
        try require(Set(buttonIDs).count == buttonIDs.count, "Tasten-IDs sind doppelt.")
        for page in config.pages { try validate(page) }
        for script in config.scripts { try validate(script) }
        if let volume = config.sound?.volume {
            try require(volume.isFinite && (0...1).contains(volume), "Die Lautstärke ist ungültig.")
        }
    }

    static func validate(_ page: DeckPage) throws {
        try require(isValidTitle(page.name) && !page.name.isEmpty, "Ein Seitenname ist leer oder zu lang.")
        try require((1...8).contains(page.columns) && (1...8).contains(page.rows), "Das Raster von „\(page.name)“ ist ungültig.")
        let slots = page.buttons.map(\.slot)
        try require(Set(slots).count == slots.count, "In „\(page.name)“ liegen zwei Tasten auf demselben Platz.")
        try require(slots.allSatisfy { (0..<page.capacity).contains($0) }, "In „\(page.name)“ liegt eine Taste außerhalb des Rasters.")
        for button in page.buttons { try validate(button) }
    }

    static func validate(_ button: DeckButton) throws {
        try require(isValidTitle(button.title), "Ein Tastentitel ist zu lang.")
        try require(isValidTitle(button.statusText ?? ""), "Ein Statustext ist zu lang.")
        try require(isValidSymbol(button.symbol), "Ein Symbolname ist ungültig.")
        try require((button.imageData?.count ?? 0) <= maximumImageBytes, "Ein Tastenbild ist zu groß.")
        try validate(button.action, insideSequence: false)
    }

    static func validate(_ action: ButtonAction, insideSequence: Bool) throws {
        switch action {
        case .none, .system, .script:
            break
        case .page:
            try require(!insideSequence, "Seitenwechsel gehen nicht in einer Mehrfachaktion.")
        case .plugin(let reference):
            try require(ManifestValidator.isValidPluginID(reference.pluginID) && ManifestValidator.isValidKey(reference.actionID), "Eine Plugin-Aktion ist ungültig.")
            try require(reference.parameters.count <= 30, "Eine Plugin-Aktion hat zu viele Parameter.")
        case .shortcut(let shortcut):
            try require((0...127).contains(shortcut.keyCode), "Ein Tastencode ist ungültig.")
            try require(shortcut.label.count <= 20, "Eine Tastenbeschriftung ist zu lang.")
        case .launchApp(let app):
            try require(app.path.hasPrefix("/") && app.path.hasSuffix(".app"), "Ein App-Pfad ist ungültig.")
        case .sequence(let steps):
            try require(!insideSequence, "Mehrfachaktionen dürfen nicht verschachtelt sein.")
            try require(steps.count <= maximumSteps, "Eine Mehrfachaktion hat zu viele Schritte.")
            for step in steps {
                try require((0...maximumDelayMilliseconds).contains(step.delayMilliseconds), "Eine Verzögerung ist ungültig.")
                try validate(step.action, insideSequence: true)
            }
        }
    }

    static func validate(_ script: Script) throws {
        try require(!script.name.isEmpty && script.name.count <= 60, "Ein Skriptname ist leer oder zu lang.")
        try require(script.path.hasPrefix("/"), "Der Pfad von „\(script.name)“ muss absolut sein.")
        try require(script.arguments.count <= 32, "„\(script.name)“ hat zu viele Argumente.")
        try require((1...600).contains(script.timeoutSeconds), "Das Zeitlimit von „\(script.name)“ muss zwischen 1 und 600 Sekunden liegen.")
    }

    static func isValidTitle(_ title: String) -> Bool {
        title.count <= maximumTitleLength
    }

    static func isValidSymbol(_ symbol: String) -> Bool {
        symbol.count <= 80 && symbol.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == ".") }
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw ConfigError.invalid(message) }
    }
}
