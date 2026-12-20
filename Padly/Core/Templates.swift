import Foundation

enum PageTemplate: String, CaseIterable, Identifiable, Sendable {
    case empty, media, development, presentation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .empty: "Leer"
        case .media: "Medien"
        case .development: "Entwicklung"
        case .presentation: "Präsentation"
        }
    }

    func page(named name: String? = nil) -> DeckPage {
        switch self {
        case .empty:
            build(name ?? "Neue Seite", 4, 3, [])
        case .media:
            build(name ?? title, 4, 3, [
                ("Zurück", "backward.fill", .slate, .system(.previousTrack)),
                ("Play", "playpause.fill", .pine, .system(.playPause)),
                ("Weiter", "forward.fill", .slate, .system(.nextTrack)),
                ("Stumm", "speaker.slash.fill", .brick, .system(.mute)),
                ("Leiser", "speaker.wave.1.fill", .graphite, .system(.volumeDown)),
                ("Lauter", "speaker.wave.3.fill", .graphite, .system(.volumeUp)),
                ("Sperren", "lock.fill", .berry, .system(.lockScreen)),
                ("Bildschirm aus", "moon.fill", .graphite, .system(.displaySleep))
            ])
        case .development:
            build(name ?? title, 4, 3, [
                ("Sichern", "square.and.arrow.down", .slate, key(1, [.command], "S")),
                ("Bauen", "hammer.fill", .bronze, key(11, [.command], "B")),
                ("Starten", "play.fill", .pine, key(15, [.command], "R")),
                ("Stoppen", "stop.fill", .brick, key(47, [.command], ".")),
                ("Suchen", "magnifyingglass", .slate, key(3, [.command, .shift], "F")),
                ("Zurück", "arrow.uturn.backward", .graphite, key(6, [.command], "Z")),
                ("Terminal", "terminal", .graphite, .launchApp(AppReference(name: "Terminal", bundleIdentifier: "com.apple.Terminal", path: "/System/Applications/Utilities/Terminal.app")))
            ])
        case .presentation:
            build(name ?? title, 3, 2, [
                ("Zurück", "arrow.left", .slate, key(123, [], "←")),
                ("Weiter", "arrow.right", .pine, key(124, [], "→")),
                ("Schwarz", "rectangle.fill", .graphite, key(11, [], "B")),
                ("Starten", "play.fill", .petrol, key(35, [.command, .option], "P")),
                ("Beenden", "xmark", .brick, key(53, [], "esc")),
                ("Lauter", "speaker.wave.3.fill", .graphite, .system(.volumeUp))
            ])
        }
    }

    private func key(_ code: Int, _ modifiers: [KeyModifier], _ label: String) -> ButtonAction {
        .shortcut(Shortcut(keyCode: code, modifiers: modifiers, label: label))
    }

    private func build(_ name: String, _ columns: Int, _ rows: Int, _ entries: [(String, String, ButtonColor, ButtonAction)]) -> DeckPage {
        let buttons = entries.enumerated().map { index, entry in
            DeckButton(slot: index, title: entry.0, symbol: entry.1, color: entry.2, action: entry.3)
        }
        return DeckPage(name: name, columns: columns, rows: rows, buttons: buttons)
    }
}
