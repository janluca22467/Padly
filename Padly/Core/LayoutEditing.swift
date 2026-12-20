import Foundation

enum LayoutError: Error, Equatable, LocalizedError {
    case notFound
    case pageFull
    case slotOutOfRange
    case tooManyButtons

    var errorDescription: String? {
        switch self {
        case .notFound: "Die Taste oder Seite gibt es nicht mehr."
        case .pageFull: "Auf dieser Seite ist kein Platz frei."
        case .slotOutOfRange: "Der Platz liegt außerhalb des Rasters."
        case .tooManyButtons: "Das Raster ist für die vorhandenen Tasten zu klein."
        }
    }
}

extension DeckConfig {
    func location(of buttonID: UUID) -> (page: Int, button: Int)? {
        for (pageIndex, page) in pages.enumerated() {
            if let buttonIndex = page.buttons.firstIndex(where: { $0.id == buttonID }) {
                return (pageIndex, buttonIndex)
            }
        }
        return nil
    }

    func button(_ id: UUID) -> DeckButton? {
        location(of: id).map { pages[$0.page].buttons[$0.button] }
    }

    mutating func updateButton(_ id: UUID, _ change: (inout DeckButton) -> Void) throws {
        guard let found = location(of: id) else { throw LayoutError.notFound }
        change(&pages[found.page].buttons[found.button])
    }

    mutating func addButton(pageID: UUID, slot: Int) throws {
        guard let index = pages.firstIndex(where: { $0.id == pageID }) else { throw LayoutError.notFound }
        guard (0..<pages[index].capacity).contains(slot) else { throw LayoutError.slotOutOfRange }
        guard pages[index].button(at: slot) == nil else { throw LayoutError.pageFull }
        pages[index].buttons.append(DeckButton(slot: slot, title: "Neu", symbol: "square.grid.2x2", color: .slate, action: .none))
    }

    mutating func moveButton(_ id: UUID, to slot: Int) throws {
        guard let found = location(of: id) else { throw LayoutError.notFound }
        guard (0..<pages[found.page].capacity).contains(slot) else { throw LayoutError.slotOutOfRange }
        let origin = pages[found.page].buttons[found.button].slot
        if let other = pages[found.page].buttons.firstIndex(where: { $0.slot == slot }) {
            pages[found.page].buttons[other].slot = origin
        }
        pages[found.page].buttons[found.button].slot = slot
    }

    @discardableResult
    mutating func duplicateButton(_ id: UUID) throws -> UUID {
        guard let found = location(of: id) else { throw LayoutError.notFound }
        guard let slot = pages[found.page].firstFreeSlot else { throw LayoutError.pageFull }
        var copy = pages[found.page].buttons[found.button]
        copy.id = UUID()
        copy.slot = slot
        pages[found.page].buttons.append(copy)
        return copy.id
    }

    mutating func deleteButton(_ id: UUID) throws {
        guard let found = location(of: id) else { throw LayoutError.notFound }
        pages[found.page].buttons.remove(at: found.button)
    }

    mutating func resizePage(_ id: UUID, columns: Int, rows: Int) throws {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { throw LayoutError.notFound }
        var page = pages[index]
        let capacity = columns * rows
        guard page.buttons.count <= capacity else { throw LayoutError.tooManyButtons }
        var used = Set<Int>()
        var displaced: [Int] = []
        for (position, button) in page.buttons.enumerated() {
            let column = button.slot % page.columns
            let row = button.slot / page.columns
            if column < columns && row < rows {
                page.buttons[position].slot = row * columns + column
                used.insert(page.buttons[position].slot)
            } else {
                displaced.append(position)
            }
        }
        var free = (0..<capacity).filter { !used.contains($0) }.makeIterator()
        for position in displaced {
            guard let slot = free.next() else { throw LayoutError.tooManyButtons }
            page.buttons[position].slot = slot
        }
        page.columns = columns
        page.rows = rows
        pages[index] = page
    }
}
