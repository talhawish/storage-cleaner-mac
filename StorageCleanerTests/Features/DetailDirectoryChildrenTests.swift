import Foundation
import XCTest
@testable import StorageCleaner

final class DetailDirectoryChildrenTests: XCTestCase {
    func testIncludesHiddenItemsWhenReviewingUnclassifiedStorage() throws {
        let root = try temporaryDirectory()
        try Data().write(to: root.appending(path: ".private-model.gguf"))
        try Data().write(to: root.appending(path: "visible.txt"))

        let level = try XCTUnwrap(
            DetailDirectoryChildren.level(for: root, includingHiddenFiles: true)
        )

        XCTAssertEqual(Set(level.urls.map(\.lastPathComponent)), [".private-model.gguf", "visible.txt"])
    }

    func testContinuesHidingHiddenItemsForOtherCategories() throws {
        let root = try temporaryDirectory()
        try Data().write(to: root.appending(path: ".private.txt"))
        try Data().write(to: root.appending(path: "visible.txt"))

        let level = try XCTUnwrap(DetailDirectoryChildren.level(for: root))

        XCTAssertEqual(level.urls.map(\.lastPathComponent), ["visible.txt"])
    }

    func testHasChildrenMatchesLevelWithoutListingEverything() throws {
        let root = try temporaryDirectory()
        let empty = root.appending(path: "empty", directoryHint: .isDirectory)
        let hiddenOnly = root.appending(path: "hidden-only", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenOnly, withIntermediateDirectories: true)
        try Data().write(to: hiddenOnly.appending(path: ".model.gguf"))
        let file = root.appending(path: "file.txt")
        try Data().write(to: file)

        XCTAssertTrue(DetailDirectoryChildren.hasChildren(for: root))
        XCTAssertFalse(DetailDirectoryChildren.hasChildren(for: empty))
        XCTAssertFalse(DetailDirectoryChildren.hasChildren(for: file))
        XCTAssertFalse(DetailDirectoryChildren.hasChildren(for: root.appending(path: "missing")))
        XCTAssertFalse(DetailDirectoryChildren.hasChildren(for: hiddenOnly))
        XCTAssertTrue(DetailDirectoryChildren.hasChildren(for: hiddenOnly, includingHiddenFiles: true))
        XCTAssertEqual(
            DetailDirectoryChildren.hasChildren(for: hiddenOnly),
            DetailDirectoryChildren.level(for: hiddenOnly) != nil
        )
    }

    func testHiddenFilesAreIncludedOnlyForStorageThatHidesInDotfiles() {
        XCTAssertTrue(DetailDirectoryChildren.includesHiddenFiles(for: .largeFolders))
        XCTAssertTrue(DetailDirectoryChildren.includesHiddenFiles(for: .localAIModels))
        XCTAssertTrue(DetailDirectoryChildren.includesHiddenFiles(for: .aiModelCaches))
        XCTAssertFalse(DetailDirectoryChildren.includesHiddenFiles(for: .xcodeArtifacts))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
