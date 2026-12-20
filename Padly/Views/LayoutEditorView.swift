import SwiftUI

struct LayoutEditorView: View {
    let model: AppModel
    @State private var pageID: UUID?
    @State private var buttonID: UUID?
    @State private var buttonToDelete: DeckButton?
    @State private var pageToDelete: DeckPage?
    @State private var hovered: Int?

    private var pages: [DeckPage] { model.store.config.pages }
    private var page: DeckPage { pages.first { $0.id == pageID } ?? pages[0] }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 180)
            Divider()
            canvas.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            inspector.frame(width: 330)
        }
        .confirmationDialog("Taste „\(buttonToDelete?.title ?? "")“ löschen?", isPresented: presence($buttonToDelete), presenting: buttonToDelete) { button in
            Button("Löschen", role: .destructive) {
                model.edit { try $0.deleteButton(button.id) }
                buttonID = nil
            }
        }
        .confirmationDialog("Seite „\(pageToDelete?.name ?? "")“ mit allen Tasten löschen?", isPresented: presence($pageToDelete), presenting: pageToDelete) { target in
            Button("Löschen", role: .destructive) {
                model.edit { $0.pages.removeAll { $0.id == target.id } }
                pageID = nil
            }
        }
    }

    private func presence<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            List(selection: Binding(get: { page.id }, set: { pageID = $0; buttonID = nil })) {
                ForEach(pages) { entry in
                    Text(entry.name).tag(entry.id)
                        .contextMenu {
                            Button("Seite löschen", role: .destructive) { pageToDelete = entry }
                                .disabled(pages.count == 1)
                        }
                }
                .onMove { source, destination in
                    model.edit { $0.pages.move(fromOffsets: source, toOffset: destination) }
                }
            }
            Menu("Neue Seite") {
                ForEach(PageTemplate.allCases) { template in
                    Button(template.title) {
                        let next = template.page()
                        model.edit { $0.pages.append(next) }
                        pageID = next.id
                    }
                }
            }
            Button("Seite löschen", role: .destructive) { pageToDelete = page }
                .disabled(pages.count == 1)
        }
        .padding(8)
    }

    private var canvas: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Seitenname", text: Binding(get: { page.name }, set: { name in
                let id = page.id
                model.edit { config in
                    guard let index = config.pages.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
                    config.pages[index].name = String(name.prefix(ConfigValidator.maximumTitleLength))
                }
            }))
            .textFieldStyle(.roundedBorder)
            HStack {
                Picker("Raster", selection: Binding(get: { GridPreset(columns: page.columns, rows: page.rows) }, set: { preset in
                    let id = page.id
                    model.edit { try $0.resizePage(id, columns: preset.columns, rows: preset.rows) }
                })) {
                    ForEach(presets) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Picker("Im Browser", selection: Binding(get: { page.fill ?? false }, set: { value in
                    let id = page.id
                    model.edit { config in
                        guard let index = config.pages.firstIndex(where: { $0.id == id }) else { return }
                        config.pages[index].fill = value
                    }
                })) {
                    Text("Ganzes Raster").tag(false)
                    Text("Tasten ausfüllen").tag(true)
                }
                .fixedSize()
            }
            if let notice = model.notice {
                Text(notice).foregroundStyle(Color.warning)
            }
            GeometryReader { proxy in
                let gap: CGFloat = 10
                let pad: CGFloat = 16
                let side = max(44, min(150, min((proxy.size.width - pad * 2 - CGFloat(page.columns - 1) * gap) / CGFloat(page.columns), (proxy.size.height - pad * 2 - CGFloat(page.rows - 1) * gap) / CGFloat(page.rows))))
                VStack(spacing: gap) {
                    ForEach(0..<page.rows, id: \.self) { row in
                        HStack(spacing: gap) {
                            ForEach(0..<page.columns, id: \.self) { column in
                                cell(row * page.columns + column).frame(width: side, height: side)
                            }
                        }
                    }
                }
                .padding(pad)
                .background(Color.chassis, in: RoundedRectangle(cornerRadius: side * 0.3 + pad * 0.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: side * 0.3 + pad * 0.5, style: .continuous).strokeBorder(.white.opacity(0.06)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
    }

    private var presets: [GridPreset] {
        let current = GridPreset(columns: page.columns, rows: page.rows)
        return GridPreset.all.contains(current) ? GridPreset.all : GridPreset.all + [current]
    }

    @ViewBuilder
    private func cell(_ slot: Int) -> some View {
        Group {
            if let button = page.button(at: slot) {
                Button { buttonID = button.id } label: { KeyFace(button: button, selected: buttonID == button.id).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help(button.title)
                    .draggable(button.id.uuidString)
                    .contextMenu {
                        Button("Duplizieren") { duplicate(button) }
                        Button("Löschen", role: .destructive) { buttonToDelete = button }
                    }
            } else {
                Button {
                    let id = page.id
                    model.edit { try $0.addButton(pageID: id, slot: slot) }
                    buttonID = page.button(at: slot)?.id
                } label: {
                    BlankKey(hovering: hovered == slot).contentShape(Rectangle())
                }
                .onHover { hovered = $0 ? slot : (hovered == slot ? nil : hovered) }
                .buttonStyle(.plain)
                .accessibilityLabel("Taste auf Platz \(slot + 1) anlegen")
            }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)), page.buttons.contains(where: { $0.id == id }) else { return false }
            model.edit { try $0.moveButton(id, to: slot) }
            return true
        }
    }

    private func duplicate(_ button: DeckButton) {
        model.edit { try $0.duplicateButton(button.id) }
    }

    @ViewBuilder
    private var inspector: some View {
        if let button = page.buttons.first(where: { $0.id == buttonID }) {
            VStack(spacing: 0) {
                ButtonEditorView(model: model, buttonID: button.id)
                    .id(button.id)
                HStack {
                    Button("Duplizieren") { duplicate(button) }
                    Spacer()
                    Button("Löschen", role: .destructive) { buttonToDelete = button }
                }
                .padding(12)
            }
        } else {
            Text("Wähle eine Taste oder klicke auf einen freien Platz, um eine anzulegen.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxHeight: .infinity)
        }
    }
}
