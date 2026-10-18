import Foundation
import XCTest
@testable import StorageCleaner

/// Project Activity walks Home without a depth limit, so app-data stores that
/// never hold maintained projects must be pruned — while user locations such
/// as iCloud Drive (`Library/Mobile Documents`) stay searchable.
final class ProjectActivityHomePruningTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func makeSwiftPackage(at relativePath: String) throws -> URL {
        let project = home.appending(path: relativePath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "// pkg".write(to: project.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
        return project
    }

    func testHomeSearchSkipsAppDataStoresAndTrash() async throws {
        let prunedLocations = [
            "Library/Containers/com.example.app/Data/Project",
            "Library/Group Containers/group.example/Project",
            "Library/Application Support/Tool/Project",
            "Library/Caches/Tool/Project",
            "Library/Developer/CoreSimulator/Devices/Project",
            ".Trash/OldProject"
        ]
        for location in prunedLocations {
            _ = try makeSwiftPackage(at: location)
        }
        let kept = try makeSwiftPackage(at: "Library/Mobile Documents/com~apple~CloudDocs/KeptProject")
        let developer = try makeSwiftPackage(at: "Developer/App")

        let snapshot = await ProjectActivityScanner(searchPaths: [home]).scan()

        XCTAssertEqual(
            Set(snapshot.projects.map { $0.path.standardizedFileURL.path }),
            [kept.standardizedFileURL.path, developer.standardizedFileURL.path]
        )
    }

    func testLibraryDataNamesOutsideALibraryFolderAreStillSearched() async throws {
        let project = try makeSwiftPackage(at: "Work/Containers/Project")

        let snapshot = await ProjectActivityScanner(searchPaths: [home]).scan()

        XCTAssertEqual(snapshot.projects.map(\.path.lastPathComponent), [project.lastPathComponent])
    }

    func testPathOnlyRulesNeedNoFilesystemAccess() {
        let library = URL(fileURLWithPath: "/nonexistent/Library", isDirectory: true)

        let skips = { (url: URL) in ProjectDiscoveryTraversalPolicy.shouldSkipHomeSearch(at: url) }

        XCTAssertTrue(skips(library.appending(path: "Containers")))
        XCTAssertTrue(skips(library.appending(path: "Caches")))
        XCTAssertTrue(skips(URL(fileURLWithPath: "/x/.Trash")))
        XCTAssertTrue(skips(URL(fileURLWithPath: "/x/node_modules")))
        XCTAssertFalse(skips(library.appending(path: "Mobile Documents")))
        XCTAssertFalse(skips(URL(fileURLWithPath: "/x/Developer")))
    }

    /// `.git` is sized once instead of walked file by file; the project's total
    /// must still equal its full allocated size, with deep object trees included.
    func testNestedGitStoreIsSizedOnceButStillCounted() async throws {
        let project = try makeSwiftPackage(at: "Developer/Repo")
        try Data(repeating: 1, count: 6_000).write(to: project.appending(path: "main.swift"))
        let objects = project.appending(path: ".git/objects/ab", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 40_000).write(to: objects.appending(path: "cdef"))
        let component = project.appending(path: "Tools/CLI", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: component.appending(path: ".git/refs", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )
        try "[package]".write(to: component.appending(path: "Cargo.toml"), atomically: true, encoding: .utf8)
        try Data(repeating: 3, count: 12_000).write(to: component.appending(path: ".git/refs/head"))

        let snapshot = await ProjectActivityScanner(searchPaths: [home]).scan()
        let info = try XCTUnwrap(snapshot.projects.first { $0.name == "Repo" })

        XCTAssertEqual(info.totalSize, FileSystemItemSizer.allocatedSize(of: project))
        XCTAssertEqual(info.dependencySize, 0, ".git is never a reclaimable dependency")
    }
}
