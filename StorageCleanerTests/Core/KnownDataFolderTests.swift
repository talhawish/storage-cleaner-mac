import XCTest
@testable import StorageCleaner

final class KnownDataFolderTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/sample", isDirectory: true)

    func testNamesKnownFoldersAndTheirContents() {
        XCTAssertEqual(title(".claude/projects"), "Claude Code chat history")
        XCTAssertEqual(title(".codex/sessions/2026"), "Codex chat history")
    }

    func testLeavesOtherFoldersUnnamed() {
        XCTAssertNil(title(".claude/projects-old"))
        XCTAssertNil(title("Work/.claude/projects"))
        XCTAssertNil(KnownDataFolder.title(for: URL(fileURLWithPath: "/tmp/.claude/projects"), home: home))
    }

    private func title(_ path: String) -> String? {
        KnownDataFolder.title(for: home.appending(path: path), home: home)
    }
}
