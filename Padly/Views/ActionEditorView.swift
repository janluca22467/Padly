import SwiftUI
import UniformTypeIdentifiers

enum ActionKind: String, CaseIterable, Identifiable {
    case none, shortcut, launchApp, system, script, sequence, plugin, page

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Keine"
        case .shortcut: "Tastenkürzel"
        case .launchApp: "App starten"
        case .system: "Systemaktion"
        case .script: "Skript"
        case .sequence: "Mehrfachaktion"
        case .plugin: "Plugin"
        case .page: "Seite wechseln"
        }
    }

    init(_ action: ButtonAction) {
        switch action {
        case .none: self = .none
        case .shortcut: self = .shortcut
        case .launchApp: self = .launchApp
        case .system: self = .system
        case .script: self = .script
        case .sequence: self = .sequence
        case .plugin: self = .plugin
        case .page: self = .page
        }
    }
}

struct ActionEditorView: View {
    let model: AppModel
    @Binding var action: ButtonAction
    let allowsSequence: Bool
    @State private var pendingKind: ActionKind?
    @State private var choosingApp = false

    private var kind: ActionKind { pendingKind ?? ActionKind(action) }
    private var scripts: [Script] { model.store.config.scripts }

    var body: some View {
        Picker("Art", selection: Binding(get: { kind }, set: select)) {
            ForEach(ActionKind.allCases.filter { allowsSequence || ($0 != .sequence && $0 != .page) }) { Text($0.title).tag($0) }
        }
        detail
            .fileImporter(isPresented: $choosingApp, allowedContentTypes: [.application]) { result in
                guard case .success(let url) = result else { return }
                let identifier = Bundle(url: url)?.bundleIdentifier ?? ""
                commit(.launchApp(AppReference(name: url.deletingPathExtension().lastPathComponent, bundleIdentifier: identifier, path: url.path(percentEncoded: false).trimmingSuffix("/"))))
            }
    }

    @ViewBuilder
    private var detail: some View {
        switch kind {
        case .none:
            EmptyView()
        case .shortcut:
            LabeledContent("Kürzel") {
                ShortcutRecorder(shortcut: currentShortcut) { commit(.shortcut($0)) }
            }
        case .launchApp:
            LabeledContent("App") {
                HStack {
                    Text(currentApp?.name ?? "Keine gewählt")
                    Button("Wählen…") { choosingApp = true }
                }
            }
        case .system:
            Picker("Funktion", selection: Binding(get: { currentCommand }, set: { if let value = $0 { commit(.system(value)) } })) {
                Text("Wählen…").tag(SystemCommand?.none)
                ForEach(SystemCommand.allCases, id: \.self) { Text($0.title).tag(SystemCommand?.some($0)) }
            }
        case .script:
            if scripts.isEmpty {
                Text("Lege zuerst im Reiter „Skripte“ ein Skript an.").foregroundStyle(.secondary)
            } else {
                Picker("Skript", selection: Binding(get: { currentScript }, set: { if let value = $0 { commit(.script(value)) } })) {
                    Text("Wählen…").tag(UUID?.none)
                    ForEach(scripts) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
        case .plugin:
            PluginActionPicker(model: model, action: $action, onCommit: { pendingKind = nil })
        case .page:
            Picker("Ziel", selection: Binding(get: { currentPage }, set: { if let value = $0 { commit(.page(value)) } })) {
                Text("Wählen…").tag(PageTarget?.none)
                Text("Nächste Seite").tag(PageTarget?.some(.next))
                Text("Vorherige Seite").tag(PageTarget?.some(.previous))
                Divider()
                ForEach(model.store.config.pages) { Text($0.name).tag(PageTarget?.some(.page($0.id))) }
            }
            Text("Die Reihenfolge von „Nächste“ und „Vorherige“ folgt der Seitenliste links. Ziehe Seiten dort, um sie umzusortieren. Auf der ersten und letzten Seite tun sie nichts.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .sequence:
            SequenceEditorView(model: model, steps: Binding(get: { currentSteps }, set: { commit(.sequence($0)) }))
        }
    }

    private var currentShortcut: Shortcut? {
        if case .shortcut(let value) = action { value } else { nil }
    }

    private var currentApp: AppReference? {
        if case .launchApp(let value) = action { value } else { nil }
    }

    private var currentCommand: SystemCommand? {
        if case .system(let value) = action { value } else { nil }
    }

    private var currentScript: UUID? {
        if case .script(let value) = action, scripts.contains(where: { $0.id == value }) { value } else { nil }
    }

    private var currentPage: PageTarget? {
        if case .page(let value) = action { value } else { nil }
    }

    private var currentSteps: [SequenceStep] {
        if case .sequence(let value) = action { value } else { [] }
    }

    private func select(_ next: ActionKind) {
        switch next {
        case .none: commit(.none)
        case .sequence: commit(.sequence(action == .none ? [] : [SequenceStep(action: action, delayMilliseconds: 0)]))
        default: pendingKind = next
        }
    }

    private func commit(_ next: ButtonAction) {
        pendingKind = nil
        action = next
    }
}

struct SequenceEditorView: View {
    let model: AppModel
    @Binding var steps: [SequenceStep]

    var body: some View {
        ForEach(steps.indices, id: \.self) { index in
            VStack(alignment: .leading) {
                HStack {
                    Text("Schritt \(index + 1)").font(.headline)
                    Spacer()
                    Button("Nach oben", systemImage: "arrow.up") { steps.swapAt(index, index - 1) }
                        .disabled(index == 0)
                    Button("Entfernen", systemImage: "minus.circle") { steps.remove(at: index) }
                }
                .labelStyle(.iconOnly)
                ActionEditorView(model: model, action: step(index, \.action, .none), allowsSequence: false)
                TextField("Verzögerung davor (ms)", value: step(index, \.delayMilliseconds, 0), format: .number)
            }
        }
        Button("Schritt hinzufügen") {
            steps.append(SequenceStep(action: .none, delayMilliseconds: 300))
        }
        .disabled(steps.count >= ConfigValidator.maximumSteps)
    }

    private func step<Value>(_ index: Int, _ path: WritableKeyPath<SequenceStep, Value>, _ fallback: Value) -> Binding<Value> {
        Binding(get: { steps.indices.contains(index) ? steps[index][keyPath: path] : fallback }, set: { value in
            if steps.indices.contains(index) { steps[index][keyPath: path] = value }
        })
    }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
