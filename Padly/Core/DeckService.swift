import Foundation

struct ActionFailure: Error, LocalizedError, Equatable {
    var reason: String
    var errorDescription: String? { reason }
}

@MainActor
protocol ActionPerforming {
    var hasAccessibility: Bool { get }
    func perform(_ action: ButtonAction, scripts: [Script]) async throws
}

@MainActor
final class DeckService {
    let store: ConfigStore
    let registry: TokenRegistry
    let gate: PairingGate
    private let performer: ActionPerforming
    let plugins: PluginManager?
    private var running: Set<UUID> = []

    static let accessibilityHint = "Am Mac fehlt die Berechtigung „Bedienungshilfen“ für Padly."
    static let scriptHint = "Das Skript wurde am Mac entfernt."
    static let emptyHint = "Dieser Taste ist am Mac noch keine Aktion zugewiesen."

    init(store: ConfigStore, registry: TokenRegistry, gate: PairingGate, performer: ActionPerforming, plugins: PluginManager? = nil) {
        self.store = store
        self.registry = registry
        self.gate = gate
        self.performer = performer
        self.plugins = plugins
    }

    func hint(for action: ButtonAction) -> String? {
        if action == .none || action == .sequence([]) { return Self.emptyHint }
        let known = Set(store.config.scripts.map(\.id))
        if !action.referencedScripts.allSatisfy(known.contains) { return Self.scriptHint }
        if case .page(.page(let id)) = action, !store.config.pages.contains(where: { $0.id == id }) { return Self.pageHint }
        if action.needsAccessibility && !performer.hasAccessibility { return Self.accessibilityHint }
        for reference in action.pluginReferences {
            if let reason = plugins == nil ? "Plugins sind hier nicht verfügbar." : plugins?.blockReason(for: reference) { return reason }
        }
        return nil
    }

    func state(for device: PairedDevice) -> StateMessage {
        let pages = store.config.pages.map { page in
            PageState(id: page.id, name: page.name, columns: page.columns, rows: page.rows, fill: page.fill ?? false, buttons: page.buttons.map { button in
                let live = live(for: button)
                return ButtonState(
                    id: button.id,
                    slot: button.slot,
                    title: live.title,
                    symbol: live.symbol,
                    image: (button.imageData ?? appIcon(button.action)).map { "data:image/png;base64," + $0.base64EncodedString() },
                    color: button.color.css,
                    textColor: button.color.textCSS,
                    hint: hint(for: button.action),
                    status: statusText(for: button),
                    page: pageTarget(button.action),
                    subtitle: live.subtitle,
                    cover: live.cover,
                    progress: live.progress
                )
            })
        }
        return StateMessage(deviceName: device.name, pages: pages, sound: soundState(), showTabs: store.config.showTabs ?? true)
    }

    func pageTarget(_ action: ButtonAction) -> String? {
        if case .page(let target) = action { target.value } else { nil }
    }

    func soundState() -> SoundState? {
        guard let settings = store.config.sound, settings.enabled, settings.volume > 0 else { return nil }
        return SoundState(name: settings.sound.rawValue, volume: min(max(settings.volume, 0), 1))
    }

    static let defaultStatus = "Erledigt"
    static let pageHint = "Die Zielseite gibt es nicht mehr."

    func statusText(for button: DeckButton) -> String? {
        guard store.config.showStatus == true else { return nil }
        let text = (button.statusText ?? "").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? Self.defaultStatus : text
    }

    func liveMessage() -> LiveMessage {
        let buttons = store.config.pages.flatMap(\.buttons).filter { !$0.action.pluginReferences.isEmpty }
        return LiveMessage(buttons: Dictionary(uniqueKeysWithValues: buttons.map { ($0.id.uuidString, live(for: $0)) }))
    }

    private func live(for button: DeckButton) -> LiveButton {
        var result = LiveButton(title: button.title, symbol: button.symbol)
        if case .plugin(let reference) = button.action, let state = plugins?.liveState(for: reference) {
            result.title = state.title ?? result.title
            result.symbol = state.symbol ?? result.symbol
            result.subtitle = state.subtitle
            result.cover = state.cover.map { "/art/\($0).jpg" }
            result.progress = state.progress.map { $0.now() }.map { ProgressState(position: $0.position, duration: $0.duration, playing: $0.playing) }
        }
        return result
    }

    func press(buttonID: UUID, requestID: String) async -> ResultMessage {
        func result(_ ok: Bool, _ message: String? = nil) -> ResultMessage {
            ResultMessage(requestID: requestID, buttonID: buttonID, ok: ok, message: message)
        }
        guard let button = store.config.button(buttonID) else { return result(false, LayoutError.notFound.errorDescription) }
        if let hint = hint(for: button.action) { return result(false, hint) }
        guard !running.contains(buttonID) else { return result(false, "Die Aktion läuft noch.") }
        if case .page = button.action { return result(true) }
        running.insert(buttonID)
        defer { running.remove(buttonID) }
        do {
            try await performer.perform(button.action, scripts: store.config.scripts)
            return result(true)
        } catch {
            return result(false, error.localizedDescription)
        }
    }
}
