import AppKit
import SwiftUI

struct ShortcutRecorder: View {
    let shortcut: Shortcut?
    let onRecord: (Shortcut) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button(monitor == nil ? shortcut?.display ?? "Aufnehmen" : "Tasten drücken…") {
            if monitor == nil { start() } else { stop() }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                onRecord(Self.shortcut(from: event))
                stop()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    static func shortcut(from event: NSEvent) -> Shortcut {
        var modifiers: [KeyModifier] = []
        if event.modifierFlags.contains(.control) { modifiers.append(.control) }
        if event.modifierFlags.contains(.option) { modifiers.append(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.append(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.append(.command) }
        return Shortcut(keyCode: Int(event.keyCode), modifiers: modifiers, label: label(for: event))
    }

    private static let named: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Leertaste", 51: "⌫", 53: "esc", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private static func label(for event: NSEvent) -> String {
        if let name = named[event.keyCode] { return name }
        let characters = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        return characters.isEmpty ? "Taste \(event.keyCode)" : String(characters.prefix(3))
    }
}
