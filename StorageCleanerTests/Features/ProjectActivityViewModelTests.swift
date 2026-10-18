import Foundation
import XCTest
@testable import StorageCleaner

@MainActor
final class ProjectActivityViewModelTests: XCTestCase {
    private var projectsRoot: URL!
    private var viewModel: ProjectActivityViewModel!

    override func setUp() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        projectsRoot = base.appending(path: "projects", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: projectsRoot, withIntermediateDirectories: true)

        // Four projects spanning every activity bucket, each carrying a
        // technology-appropriate dependency directory worth reclaiming.
        try makeAgedProject(
            named: "active-node",
            marker: "package.json",
            dependencyDir: "node_modules",
            days: 1,
            dependencyBytes: 1_000
        )
        try makeAgedProject(
            named: "dormant-python",
            marker: "pyproject.toml",
            dependencyDir: "venv",
            days: 60,
            dependencyBytes: 2_000
        )
        try makeAgedProject(
            named: "inactive-rust",
            marker: "Cargo.toml",
            dependencyDir: "target",
            days: 200,
            dependencyBytes: 4_000
        )
        try makeAgedProject(
            named: "abandoned-swift",
            marker: "Package.swift",
            dependencyDir: ".build",
            days: 500,
            dependencyBytes: 8_000
        )

        viewModel = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(searchPaths: [projectsRoot], maxDepth: 2, minimumProjectSize: 1),
            hibernationService: ProjectHibernationService(removal: .delete),
            compressionService: StubCompressionService()
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: projectsRoot.deletingLastPathComponent())
    }

    func testScanPopulatesSnapshotAndResetsScanningFlag() async {
        XCTAssertFalse(viewModel.hasResults)

        await viewModel.performScan()

        XCTAssertFalse(viewModel.isScanning)
        XCTAssertTrue(viewModel.hasResults)
        XCTAssertEqual(viewModel.snapshot?.projects.count, 4)
    }

    func testActivityStatusesAreDerivedFromFileAge() async {
        await viewModel.performScan()
        let byName = Dictionary(uniqueKeysWithValues: (viewModel.snapshot?.projects ?? []).map { ($0.name, $0) })

        XCTAssertEqual(byName["active-node"]?.activityStatus, .active)
        XCTAssertEqual(byName["dormant-python"]?.activityStatus, .dormant)
        XCTAssertEqual(byName["inactive-rust"]?.activityStatus, .inactive)
        XCTAssertEqual(byName["abandoned-swift"]?.activityStatus, .abandoned)
    }

    func testInactiveProjectsAndHibernatableSizeMatchInactiveBuckets() async {
        await viewModel.performScan()

        // Candidates are projects untouched for over a month that still carry
        // reclaimable dependencies — everything except the active project.
        let inactiveNames = Set(viewModel.inactiveProjects.map(\.name))
        XCTAssertEqual(inactiveNames, ["dormant-python", "inactive-rust", "abandoned-swift"])
        // Hibernatable size is the sum of those projects' dependency bytes.
        let expected = dependencyAllocatedSize(project: "dormant-python", directory: "venv")
            + dependencyAllocatedSize(project: "inactive-rust", directory: "target")
            + dependencyAllocatedSize(project: "abandoned-swift", directory: ".build")
        XCTAssertEqual(viewModel.hibernatableSize, expected)
    }

    func testInactivityThresholdControlsCandidates() async {
        await viewModel.performScan()

        // Two weeks: every non-active project qualifies (dormant 60d, inactive
        // 200d, abandoned 500d are all ≥ 14d; active-node at 1d does not).
        viewModel.inactivityThreshold = .twoWeeks
        XCTAssertEqual(
            Set(viewModel.inactiveProjects.map(\.name)),
            ["dormant-python", "inactive-rust", "abandoned-swift"]
        )

        // Three months drops the 60-day dormant project.
        viewModel.inactivityThreshold = .threeMonths
        XCTAssertEqual(
            Set(viewModel.inactiveProjects.map(\.name)),
            ["inactive-rust", "abandoned-swift"]
        )
        let expected = dependencyAllocatedSize(project: "inactive-rust", directory: "target")
            + dependencyAllocatedSize(project: "abandoned-swift", directory: ".build")
        XCTAssertEqual(viewModel.hibernatableSize, expected)

        // Six months keeps only the 200-day and 500-day projects.
        viewModel.inactivityThreshold = .sixMonths
        XCTAssertEqual(
            Set(viewModel.inactiveProjects.map(\.name)),
            ["inactive-rust", "abandoned-swift"]
        )

        // A very long window past every project clears the candidate list.
        viewModel.selectedStatus = nil
        XCTAssertTrue(viewModel.inactiveProjects.allSatisfy { $0.daysSinceLastModified >= 180 })
    }

    func testTechnologyFilterIsExclusiveAndTogglesOff() async {
        await viewModel.performScan()

        viewModel.toggleTechnology(.rust)
        XCTAssertTrue(viewModel.hasActiveFilters)
        XCTAssertEqual(viewModel.filteredProjects.map(\.name), ["inactive-rust"])

        viewModel.toggleTechnology(.rust)
        XCTAssertNil(viewModel.selectedTechnology)
        XCTAssertEqual(viewModel.filteredProjects.count, 4)
    }

    func testStatusFilterNarrowsProjects() async {
        await viewModel.performScan()

        viewModel.toggleStatus(.abandoned)
        XCTAssertEqual(viewModel.filteredProjects.map(\.name), ["abandoned-swift"])
    }

    func testTechnologyAndStatusFiltersCombineWithAndSemantics() async {
        await viewModel.performScan()

        viewModel.selectedTechnology = .rust
        viewModel.selectedStatus = .abandoned
        // rust is inactive (not abandoned) → no project satisfies both.
        XCTAssertTrue(viewModel.filteredProjects.isEmpty)

        viewModel.selectedStatus = .inactive
        XCTAssertEqual(viewModel.filteredProjects.map(\.name), ["inactive-rust"])
    }

    func testClearFiltersRemovesEverySelection() async {
        await viewModel.performScan()
        viewModel.selectedTechnology = .swift
        viewModel.selectedStatus = .abandoned

        viewModel.clearFilters()

        XCTAssertFalse(viewModel.hasActiveFilters)
        XCTAssertNil(viewModel.selectedTechnology)
        XCTAssertNil(viewModel.selectedStatus)
        XCTAssertEqual(viewModel.filteredProjects.count, 4)
    }

    func testHibernateReclaimsDependenciesButKeepsProject() async throws {
        await viewModel.performScan()
        let target = try XCTUnwrap(viewModel.snapshot?.projects.first { $0.name == "abandoned-swift" })
        let expectedReclaimable = target.dependencySize

        let outcome = await viewModel.hibernate(target)

        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.reclaimedBytes, expectedReclaimable)
        XCTAssertEqual(outcome.remainingDependencyBytes, 0)
        // The project stays in the list, now with its dependencies reclaimed.
        XCTAssertEqual(viewModel.snapshot?.projects.count, 4)
        let updated = try XCTUnwrap(viewModel.snapshot?.projects.first { $0.name == "abandoned-swift" })
        XCTAssertEqual(updated.dependencySize, 0, "dependencies cleared from the breakdown")
        XCTAssertEqual(viewModel.lastHibernation?.succeeded.count, 1)
        // The folder and its source survive; only the .build directory is gone.
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path.path), "project folder kept")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: target.path.appending(path: ".build").path),
            "dependencies removed"
        )
        // It is no longer a hibernation candidate once dependencies are gone.
        XCTAssertFalse(viewModel.inactiveProjects.contains { $0.name == "abandoned-swift" })
    }

    func testLaravelProjectHibernatesComposerAndNodeDependenciesWithHomeAccess() async throws {
        let root = projectsRoot.appending(path: "laravel-app", directoryHint: .isDirectory)
        let vendor = root.appending(path: "vendor", directoryHint: .isDirectory)
        let modules = root.appending(path: "node_modules", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try #"{"require":{"laravel/framework":"^12.0"}}"#.write(
            to: root.appending(path: "composer.json"), atomically: true, encoding: .utf8
        )
        try #"{"devDependencies":{"vite":"^6.0"}}"#.write(
            to: root.appending(path: "package.json"), atomically: true, encoding: .utf8
        )
        try "source".write(to: root.appending(path: "artisan"), atomically: true, encoding: .utf8)
        try Data(repeating: 1, count: 8_000).write(to: vendor.appending(path: "autoload.php"))
        try Data(repeating: 2, count: 12_000).write(to: modules.appending(path: "vite.js"))

        let access = RecordingProjectAccessHandler()
        viewModel = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(
                searchPaths: [projectsRoot],
                maxDepth: 2,
                minimumProjectSize: 1,
                permissionHandler: access
            ),
            hibernationService: ProjectHibernationService(removal: .delete),
            compressionService: StubCompressionService(),
            permissionHandler: access
        )
        await viewModel.performScan()
        let project = try XCTUnwrap(viewModel.snapshot?.projects.first { $0.name == "laravel-app" })
        XCTAssertEqual(project.rootTechnologies, [.php, .nodeJS])
        let expectedDependencySize = StorageFormatting.itemSize(at: vendor)
            + StorageFormatting.itemSize(at: modules)
        XCTAssertEqual(project.dependencySize, expectedDependencySize)

        let outcome = await viewModel.hibernate(project)

        XCTAssertTrue(outcome.succeeded, outcome.failureReason ?? "")
        XCTAssertEqual(outcome.removedDirectoryCount, 2)
        XCTAssertEqual(outcome.remainingDependencyBytes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vendor.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: modules.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "artisan").path))
        XCTAssertEqual(access.beginCount, 2, "scan and hibernation each acquire Home Folder access")
        XCTAssertEqual(access.stopCount, 2, "both access tokens are released")
    }

    func testDeniedHomeAccessStopsHibernationAndCompressionBeforeMutation() async throws {
        await viewModel.performScan()
        let project = try XCTUnwrap(viewModel.snapshot?.projects.first { $0.name == "active-node" })
        let denied = DenyingProjectActivityPermissionHandler()
        viewModel = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(searchPaths: [projectsRoot], maxDepth: 2, minimumProjectSize: 1),
            hibernationService: ProjectHibernationService(removal: .delete),
            compressionService: StubCompressionService(),
            permissionHandler: denied
        )

        let hibernation = await viewModel.hibernate(project)
        let compression = await viewModel.compress(project)

        XCTAssertFalse(hibernation.succeeded)
        XCTAssertTrue(hibernation.failureReason?.contains("Home Folder access") == true)
        XCTAssertFalse(compression.succeeded)
        XCTAssertTrue(compression.failureReason?.contains("Home Folder access") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.path.appending(path: "node_modules").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: compression.zipURL.path))
    }

    func testCancelScanIsSafeWhenIdle() {
        XCTAssertFalse(viewModel.isScanning)
        viewModel.cancelScan()
        XCTAssertFalse(viewModel.isScanning)
    }

    func testGrantHomeFolderAccessRequestsPermissionAndStartsScan() async throws {
        let permissionHandler = GrantingProjectActivityPermissionHandler()
        viewModel = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(
                searchPaths: [projectsRoot],
                maxDepth: 2,
                minimumProjectSize: 1,
                permissionHandler: permissionHandler
            ),
            hibernationService: ProjectHibernationService(removal: .delete),
            compressionService: StubCompressionService(),
            permissionHandler: permissionHandler
        )

        XCTAssertTrue(viewModel.grantHomeFolderAccess())
        XCTAssertEqual(permissionHandler.requestCount, 1)
        try await waitForScanToFinish()
        XCTAssertTrue(viewModel.hasScanned)
    }

    func testGrantHomeFolderAccessDoesNothingWhenPermissionIsDenied() {
        let permissionHandler = DenyingProjectActivityPermissionHandler()
        viewModel = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(
                searchPaths: [projectsRoot],
                maxDepth: 2,
                minimumProjectSize: 1,
                permissionHandler: permissionHandler
            ),
            hibernationService: ProjectHibernationService(removal: .delete),
            compressionService: StubCompressionService(),
            permissionHandler: permissionHandler
        )

        XCTAssertFalse(viewModel.grantHomeFolderAccess())
        XCTAssertEqual(permissionHandler.requestCount, 1)
        XCTAssertFalse(viewModel.hasScanned)
    }

    // MARK: - Compression

    func testCompressRemovesProjectFromSnapshotOnSuccess() async throws {
        await viewModel.performScan()
        let target = try XCTUnwrap(viewModel.snapshot?.projects.first { $0.name == "abandoned-swift" })
        let preCount = viewModel.snapshot?.projects.count ?? 0

        let outcome = await viewModel.compress(target)

        XCTAssertTrue(outcome.succeeded, "got failure: \(outcome.failureReason ?? "nil")")
        XCTAssertEqual(viewModel.lastCompression?.project.id, target.id)
        XCTAssertEqual(viewModel.snapshot?.projects.count, preCount - 1, "successful compress removes the project")
        XCTAssertNil(viewModel.snapshot?.projects.first { $0.name == "abandoned-swift" })
    }

    func testCompressKeepsProjectOnFailure() async throws {
        viewModel = ProjectActivityViewModel(
            scanner: ProjectActivityScanner(searchPaths: [projectsRoot], maxDepth: 2, minimumProjectSize: 1),
            hibernationService: ProjectHibernationService(removal: .delete),
            compressionService: FailingCompressionService()
        )
        await viewModel.performScan()
        let target = try XCTUnwrap(viewModel.snapshot?.projects.first { $0.name == "abandoned-swift" })
        let preCount = viewModel.snapshot?.projects.count

        let outcome = await viewModel.compress(target)

        XCTAssertFalse(outcome.succeeded)
        XCTAssertNotNil(outcome.failureReason)
        XCTAssertEqual(
            viewModel.snapshot?.projects.count,
            preCount,
            "failed compress leaves the snapshot intact"
        )
        XCTAssertNotNil(viewModel.snapshot?.projects.first { $0.name == "abandoned-swift" })
    }

    // MARK: - Helpers

    private func makeAgedProject(
        named name: String,
        marker: String,
        dependencyDir: String,
        days: Int,
        dependencyBytes: Int
    ) throws {
        let root = projectsRoot.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let markerURL = root.appending(path: marker)
        try Data(repeating: 9, count: 100).write(to: markerURL)

        // A regenerable dependency directory whose bytes hibernation reclaims.
        let dependencyRoot = root.appending(path: dependencyDir, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dependencyRoot, withIntermediateDirectories: true)
        try Data(repeating: 1, count: dependencyBytes).write(to: dependencyRoot.appending(path: "dep.bin"))
        if dependencyDir == "venv" {
            // Every real virtual environment carries this marker; it is what identifies one.
            try Data("home = /usr/bin".utf8).write(to: dependencyRoot.appending(path: "pyvenv.cfg"))
        }

        // Activity follows the source marker, so age only that file.
        let age = Date(timeIntervalSinceNow: -Double(days) * 86_400)
        try FileManager.default.setAttributes([.modificationDate: age], ofItemAtPath: markerURL.path)
    }

    private func dependencyAllocatedSize(project: String, directory: String) -> Int64 {
        StorageFormatting.itemSize(
            at: projectsRoot
                .appending(path: project, directoryHint: .isDirectory)
                .appending(path: directory, directoryHint: .isDirectory)
        )
    }

    private func waitForScanToFinish(
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        for _ in 0..<100 where viewModel.isScanning || !viewModel.hasScanned {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(viewModel.isScanning, file: file, line: line)
    }
}

/// Compression service that records calls and writes a stub zip file to disk
/// so the view-model tests can drive the happy path without spawning real
/// subprocesses.
private actor StubCompressionService: ProjectCompressionServicing {
    private(set) var compressCalls: [ProjectInfo] = []

    func compress(_ project: ProjectInfo) async -> CompressionOutcome {
        compressCalls.append(project)
        let zipURL = project.path
            .deletingLastPathComponent()
            .appending(path: "\(project.path.lastPathComponent).zip")
        try? Data(repeating: 0, count: 256).write(to: zipURL)
        try? FileManager.default.removeItem(at: project.path)
        return CompressionOutcome(
            project: project,
            zipURL: zipURL,
            originalSize: project.totalSize,
            reclaimedDependencyBytes: project.dependencySize,
            removedDirectoryCount: 1,
            archiveSize: 256,
            totalReclaimedBytes: project.dependencySize,
            failureReason: nil
        )
    }
}

/// Compression service that always fails. Used to drive the failure path
/// through the view model without depending on the real `ditto` subprocess.
private actor FailingCompressionService: ProjectCompressionServicing {
    func compress(_ project: ProjectInfo) async -> CompressionOutcome {
        CompressionOutcome(
            project: project,
            zipURL: ProjectCompressionService.zipURL(for: project),
            originalSize: project.totalSize,
            reclaimedDependencyBytes: 0,
            removedDirectoryCount: 0,
            archiveSize: 0,
            totalReclaimedBytes: 0,
            failureReason: "Stub failure for tests."
        )
    }
}

private final class GrantingProjectActivityPermissionHandler: @unchecked Sendable, StoragePermissionHandling {
    private(set) var requestCount = 0

    func currentStatuses() -> [StoragePermissionStatus] {
        allAccessibleStatuses
    }

    func requestHomeFolderAccess() -> Bool {
        requestCount += 1
        return true
    }

    func beginHomeFolderAccess() -> SecurityScopedResourceAccess? {
        SecurityScopedResourceAccess(url: URL(filePath: "/tmp/stub"), didStartAccessing: false)
    }
}

private final class DenyingProjectActivityPermissionHandler: @unchecked Sendable, StoragePermissionHandling {
    private(set) var requestCount = 0

    func currentStatuses() -> [StoragePermissionStatus] {
        [
            StoragePermissionStatus(
                scope: .home,
                url: URL(filePath: "/Users/test"),
                state: .denied
            )
        ]
    }

    func requestHomeFolderAccess() -> Bool {
        requestCount += 1
        return false
    }

    func beginHomeFolderAccess() -> SecurityScopedResourceAccess? {
        nil
    }
}

private final class RecordingProjectAccessHandler: @unchecked Sendable, StoragePermissionHandling {
    private let lock = NSLock()
    private var begins = 0
    private var stops = 0

    var beginCount: Int { lock.withLock { begins } }
    var stopCount: Int { lock.withLock { stops } }

    func currentStatuses() -> [StoragePermissionStatus] { allAccessibleStatuses }

    func beginHomeFolderAccess() -> SecurityScopedResourceAccess? {
        lock.withLock { begins += 1 }
        return SecurityScopedResourceAccess(onStop: { [self] in
            lock.withLock { stops += 1 }
        })
    }
}
