import XCTest
@testable import StorageCleaner

/// Invariants that keep Quick Clean's option list, the regenerable-content policy, and the cleanup
/// audit consistent as categories are added.
final class QuickCleanRegistryTests: XCTestCase {
    func testOptionIDsAreUnique() {
        let ids = CleanupOptionsRegistry.allOptions.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testPathOptionsListPathsAndDynamicOptionsDoNotRemoveFoldersByPath() {
        for option in CleanupOptionsRegistry.allOptions {
            switch option.source {
            case .paths, .aiModelStores:
                XCTAssertFalse(option.paths.isEmpty, "\(option.id) has nothing to scan")
            case .docker, .unavailableSimulators, .simulatorsAndEmulators, .inactiveProjects, .projectBuildOutput:
                XCTAssertTrue(option.paths.isEmpty, "\(option.id) must not also delete fixed folders")
            case .androidStudio:
                break
            }
        }
    }

    /// Every safe, default-on cache path is deleted outright (space freed now), so a one-click
    /// clean never quietly fills the Trash instead.
    func testSafeDefaultCachePathsAreRegenerable() {
        let options = CleanupOptionsRegistry.allOptions.filter { $0.isSafeByDefault && $0.source == .paths }
        for option in options where option.id != "tmp-files" {
            for path in option.paths {
                let url = URL(fileURLWithPath: UserHomeDirectory.expandingTilde(in: path))
                XCTAssertTrue(RegenerableContentPolicy.isRegenerable(url), "\(path) in \(option.id) is not regenerable")
            }
        }
    }

    func testPoetryEnvironmentsAndPrivateSpecReposAreNeverOffered() {
        let paths = CleanupOptionsRegistry.allOptions.flatMap(\.paths)
        XCTAssertFalse(paths.contains("~/Library/Caches/pypoetry"), "Poetry keeps virtualenvs in its cache root")
        XCTAssertTrue(paths.contains("~/Library/Caches/pypoetry/cache"))
        XCTAssertFalse(paths.contains("~/.cocoapods/repos"), "private spec repos aren't re-created")
    }

    func testProjectArtifactsAreAuditedUnderTheirTechnology() {
        let project = URL(fileURLWithPath: "/tmp/app")
        XCTAssertEqual(
            CleanupOptionsRegistry.storageKind(forURL: project.appending(path: "node_modules")),
            .nodeDependencies
        )
        XCTAssertEqual(CleanupOptionsRegistry.storageKind(forURL: project.appending(path: "target")), .rustDependencies)
        XCTAssertEqual(
            CleanupOptionsRegistry.storageKind(forURL: project.appending(path: ".venv")),
            .pythonDependencies
        )
        XCTAssertNil(CleanupOptionsRegistry.storageKind(forURL: project.appending(path: "src")))
    }

    func testNewProjectBuildFoldersAreRegenerableOnlyBesideTheirManifest() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "regen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appending(path: ".output", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(output))

        try Data("{}".utf8).write(to: root.appending(path: "package.json"))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(output))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(root.appending(path: ".tox")))
    }

    func testInactivityThresholdFallsBackToDefault() {
        XCTAssertEqual(InactivityThreshold(rawValue: 0) ?? InactivityThreshold.defaultValue, .oneMonth)
    }
}
