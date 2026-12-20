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
    private let isEditingLocked: () -> Bool
    private var running: Set<UUID> = []

    static let accessibilityHint = "Am Mac fehlt die Berechtigung „Bedienungshilfen“ für Padly."
    static let scriptHint = "Das Skript wurde am Mac entfernt."
    static let emptyHint = "Dieser Taste ist am Mac noch keine Aktion zugewiesen."

    init(store: ConfigStore, registry: TokenRegistry, gate: PairingGate, performer: ActionPerforming, isEditingLocked: @escaping () -> Bool) {
        self.store = store
        self.registry = registry
        self.gate = gate
        self.performer = performer
        self.isEditingLocked = isEditingLocked
    }

    func hint(for action: ButtonAction) -> String? {
        if action == .none || action == .sequence([]) { return Self.emptyHint }
        let known = Set(store.config.scripts.map(\.id))
        if !action.referencedScripts.allSatisfy(known.contains) { return Self.scriptHint }
        if action.needsAccessibility && !performer.hasAccessibility { return Self.accessibilityHint }
        return nil
    }

    func state(for device: PairedDevice) -> StateMessage {
        let pages = store.config.pages.map { page in
            PageState(id: page.id, name: page.name, columns: page.columns, rows: page.rows, buttons: page.buttons.map { button in
                ButtonState(
                    id: button.id,
                    slot: button.slot,
                    title: button.title,
                    symbol: button.symbol,
                    image: button.imageData.map { "data:image/png;base64," + $0.base64EncodedString() },
                    color: button.color.rawValue,
                    hint: hint(for: button.action)
                )
            })
        }
        let colors = Dictionary(uniqueKeysWithValues: ButtonColor.allCases.map { ($0.rawValue, String(format: "#%06x", $0.hex)) })
        return StateMessage(deviceName: device.name, editingLocked: isEditingLocked(), symbols: SymbolCatalog.names, colors: colors, pages: pages)
    }

    func press(buttonID: UUID, requestID: String) async -> ResultMessage {
        func result(_ ok: Bool, _ message: String? = nil) -> ResultMessage {
            ResultMessage(requestID: requestID, buttonID: buttonID, ok: ok, message: message)
        }
        guard let button = store.config.button(buttonID) else { return result(false, LayoutError.notFound.errorDescription) }
        if let hint = hint(for: button.action) { return result(false, hint) }
        guard !running.contains(buttonID) else { return result(false, "Die Aktion läuft noch.") }
        running.insert(buttonID)
        defer { running.remove(buttonID) }
        do {
            try await performer.perform(button.action, scripts: store.config.scripts)
            return result(true)
        } catch {
            return result(false, error.localizedDescription)
        }
    }

    func edit(_ command: EditCommand) throws {
        guard !isEditingLocked() else { throw ActionFailure(reason: "Bearbeiten ist am Mac gesperrt.") }
        try store.apply { config in
            switch command {
            case let .update(id, title, symbol, color):
                try config.updateButton(id) {
                    $0.title = title
                    $0.symbol = symbol
                    $0.color = color
                }
            case let .add(pageID, slot):
                try config.addButton(pageID: pageID, slot: slot)
            case let .move(id, slot):
                try config.moveButton(id, to: slot)
            case let .duplicate(id):
                try config.duplicateButton(id)
            case let .delete(id):
                try config.deleteButton(id)
            }
        }
    }
}
