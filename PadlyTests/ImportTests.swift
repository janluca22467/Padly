import XCTest
@testable import Padly

@MainActor
final class ImportTests: XCTestCase {
    private var directory = URL.temporaryDirectory

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "PadlyTests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func backups() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory.appending(path: "Backups"), includingPropertiesForKeys: nil)) ?? []
    }

    func testImportReplacesConfigAndBacksUpPreviousState() throws {
        let store = ConfigStore(directory: directory)
        let before = store.config
        let incoming = DeckConfig(pages: [PageTemplate.presentation.page()], scripts: [])
        try store.importData(JSONEncoder().encode(incoming))
        XCTAssertEqual(store.config, incoming)
        XCTAssertEqual(backups().count, 1)
        XCTAssertEqual(try ConfigValidator.decode(Data(contentsOf: XCTUnwrap(backups().first))), before)
        XCTAssertEqual(ConfigStore(directory: directory).config, incoming)
    }

    func testBrokenImportChangesNothing() throws {
        let store = ConfigStore(directory: directory)
        let before = store.config
        var overlapping = before
        overlapping.pages[0].buttons[1].slot = 0
        var newer = before
        newer.version = 99
        for data in [Data("{".utf8), try JSONEncoder().encode(overlapping), try JSONEncoder().encode(newer)] {
            XCTAssertThrowsError(try store.importData(data))
        }
        XCTAssertEqual(store.config, before)
        XCTAssertTrue(backups().isEmpty)
    }

    func testExportCanBeImportedAgain() throws {
        let store = ConfigStore(directory: directory)
        let exported = try store.exportData()
        XCTAssertEqual(try ConfigValidator.decode(exported), store.config)
    }

    func testDamagedFileIsKeptAndReplaced() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("kaputt".utf8).write(to: directory.appending(path: "config.json"))
        let store = ConfigStore(directory: directory)
        XCTAssertNotNil(store.lastError)
        XCTAssertFalse(store.config.pages.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("config-defekt-") })
    }

    func testTemplatesAreValid() throws {
        for template in PageTemplate.allCases {
            try ConfigValidator.validate(template.page())
        }
        for name in IconSet.names {
            XCTAssertNotNil(NSImage(data: IconSet.svg(name)), name)
        }
        for template in PageTemplate.allCases {
            XCTAssertTrue(template.page().buttons.allSatisfy { IconSet.contains($0.symbol) }, template.title)
        }
    }

    func testResizeKeepsAllButtons() throws {
        var config = DeckConfig(pages: [PageTemplate.media.page()], scripts: [])
        try config.resizePage(config.pages[0].id, columns: 3, rows: 3)
        try ConfigValidator.validate(config)
        XCTAssertEqual(config.pages[0].buttons.count, 8)
        XCTAssertThrowsError(try config.resizePage(config.pages[0].id, columns: 2, rows: 2))
    }
}
