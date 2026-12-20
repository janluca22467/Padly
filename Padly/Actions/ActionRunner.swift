import AppKit
import ApplicationServices

@MainActor
struct ActionRunner: ActionPerforming {
    var plugins: PluginManager?

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    func perform(_ action: ButtonAction, scripts: [Script]) async throws {
        switch action {
        case .none:
            throw ActionFailure(reason: DeckService.emptyHint)
        case .shortcut(let shortcut):
            try requireAccessibility()
            try press(CGKeyCode(shortcut.keyCode), flags: Self.flags(shortcut.modifiers))
        case .launchApp(let app):
            try await launch(app)
        case .system(let command):
            try await perform(command)
        case .script(let id):
            guard let script = scripts.first(where: { $0.id == id }) else { throw ActionFailure(reason: DeckService.scriptHint) }
            try await ScriptRunner.run(script)
        case .page:
            return
        case .plugin(let reference):
            guard let plugins else { throw ActionFailure(reason: "Plugins sind hier nicht verfügbar.") }
            try await plugins.invoke(reference)
        case .sequence(let steps):
            for step in steps {
                try await Task.sleep(for: .milliseconds(step.delayMilliseconds))
                try await perform(step.action, scripts: scripts)
            }
        }
    }

    static func flags(_ modifiers: [KeyModifier]) -> CGEventFlags {
        modifiers.reduce(into: CGEventFlags()) { flags, modifier in
            switch modifier {
            case .control: flags.insert(.maskControl)
            case .option: flags.insert(.maskAlternate)
            case .shift: flags.insert(.maskShift)
            case .command: flags.insert(.maskCommand)
            }
        }
    }

    private func requireAccessibility() throws {
        if !hasAccessibility { throw ActionFailure(reason: DeckService.accessibilityHint) }
    }

    private func press(_ keyCode: CGKeyCode, flags: CGEventFlags) throws {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            throw ActionFailure(reason: "Der Tastendruck konnte nicht erzeugt werden.")
        }
        if (123...126).contains(keyCode) {
            down.flags = flags.union([.maskNumericPad, .maskSecondaryFn])
            up.flags = down.flags
        } else {
            down.flags = flags
            up.flags = flags
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func mediaKey(_ key: Int) throws {
        for isDown in [true, false] {
            let state = isDown ? 0xA : 0xB
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: (key << 16) | (state << 8),
                data2: -1
            )?.cgEvent else {
                throw ActionFailure(reason: "Die Medientaste konnte nicht erzeugt werden.")
            }
            event.post(tap: .cghidEventTap)
        }
    }

    private func perform(_ command: SystemCommand) async throws {
        if command == .displaySleep {
            try await ScriptRunner.run(Script(name: "Bildschirm aus", path: "/usr/bin/pmset", arguments: ["displaysleepnow"], timeoutSeconds: 10))
            return
        }
        try requireAccessibility()
        switch command {
        case .volumeUp: try mediaKey(0)
        case .volumeDown: try mediaKey(1)
        case .mute: try mediaKey(7)
        case .playPause: try mediaKey(16)
        case .nextTrack: try mediaKey(17)
        case .previousTrack: try mediaKey(18)
        case .lockScreen: try press(12, flags: [.maskCommand, .maskControl])
        case .displaySleep: break
        }
    }

    private func launch(_ app: AppReference) async throws {
        let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier)
        let url = resolved ?? URL(filePath: app.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ActionFailure(reason: "„\(app.name)“ wurde auf dem Mac nicht gefunden.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            throw ActionFailure(reason: "„\(app.name)“ ließ sich nicht öffnen.")
        }
    }
}
