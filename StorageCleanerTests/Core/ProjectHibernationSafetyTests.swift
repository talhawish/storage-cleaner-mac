import Foundation
import XCTest
@testable import StorageCleaner

/// Hibernation must only ever remove generated output, never hand-written folders that happen to
/// share a build-output name.
final class ProjectHibernationSafetyTests: XCTestCase {
    private var workingDirectory: URL!
    private let service = ProjectHibernationService(removal: .delete)

    override func setUpWithError() throws {
        workingDirectory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workingDirectory)
    }

    func testHibernateNeverRemovesHandWrittenFoldersThatShareBuildOutputNames() async throws {
        let root = workingDirectory.appending(path: "node-app", directoryHint: .isDirectory)
        let nodeModules = root.appending(path: "node_modules/pkg", directoryHint: .isDirectory)
        let scriptsBuild = root.appending(path: "scripts/build", directoryHint: .isDirectory)
        let configEnv = root.appending(path: "config/env", directoryHint: .isDirectory)
        for directory in [nodeModules, scriptsBuild, configEnv] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 2_000).write(to: directory.appending(path: "file.js"))
        }
        try "{}".write(to: root.appending(path: "package.json"), atomically: true, encoding: .utf8)
        let project = ProjectInfo(
            name: "node-app",
            path: root,
            technology: .nodeJS,
            lastModifiedDate: .distantPast,
            totalSize: StorageFormatting.itemSize(at: root),
            childProjectCount: 0,
            dependencySize: StorageFormatting.itemSize(at: root.appending(path: "node_modules"))
        )

        let outcome = await service.hibernate(project)

        XCTAssertEqual(outcome.removedDirectoryCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "node_modules").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: scriptsBuild.path), "scripts/build is source")
        XCTAssertTrue(FileManager.default.fileExists(atPath: configEnv.path), "config/env is source")
    }
}
