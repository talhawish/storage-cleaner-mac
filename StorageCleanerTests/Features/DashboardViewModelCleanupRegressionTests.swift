import Foundation
import XCTest
@testable import StorageCleaner

@MainActor
final class DashboardViewModelCleanupRegressionTests: XCTestCase {
    func testCLIProgramRemovalPrunesSnapshotPathsAndCounts() async {
        let removed = URL(fileURLWithPath: "/Users/test/.local/share/tool-a", isDirectory: true)
        let kept = URL(fileURLWithPath: "/Users/test/.local/share/tool-b", isDirectory: true)
        let viewModel = makeViewModel(
            finding: StorageFinding(
                kind: .cliApps,
                domain: .cliTooling,
                bytes: 100,
                itemCount: 2,
                safety: .review,
                examples: [],
                filePaths: [removed, kept],
                pathBytes: [removed: 40, kept: 60]
            ),
            cliSizes: [removed: 40]
        )
        await loadSnapshot(in: viewModel)

        _ = await viewModel.removeCLIPrograms([removed])

        let finding = viewModel.snapshot?.findings.first
        XCTAssertEqual(finding?.filePaths, [kept])
        XCTAssertEqual(finding?.itemCount, 1)
        XCTAssertEqual(finding?.bytes, 60)
        XCTAssertEqual(finding?.pathBytes, [kept: 60])
    }

    func testRuntimeRemovalPrunesSnapshotEvenWhenMeasuredBytesAreZero() async {
        let removed = URL(fileURLWithPath: "/Users/test/.pyenv/versions/3.10.0", isDirectory: true)
        let kept = URL(fileURLWithPath: "/Users/test/.pyenv/versions/3.11.0", isDirectory: true)
        let store = SpyHistoryStore()
        let viewModel = makeViewModel(
            finding: StorageFinding(
                kind: .runtimeVersions,
                domain: .cliTooling,
                bytes: 100,
                itemCount: 2,
                safety: .review,
                examples: [],
                filePaths: [removed, kept]
            ),
            cliSizes: [removed: 0],
            historyStore: store
        )
        await loadSnapshot(in: viewModel)

        let result = await viewModel.removeRuntimeVersions([removed])

        XCTAssertEqual(result.totalBytesReclaimed, 0)
        XCTAssertEqual(viewModel.snapshot?.findings.first?.filePaths, [kept])
        XCTAssertEqual(viewModel.snapshot?.findings.first?.itemCount, 1)
        XCTAssertEqual(store.recordedCleanups.count, 1)
        XCTAssertEqual(store.recordedCleanups.first?.first?.kind, .runtimeVersions)
        XCTAssertEqual(store.recordedCleanups.first?.first?.bytesReclaimed, 0)
    }

    func testDeletePrunesPathWhenDeletedURLHasTrailingSlash() async {
        let scanned = URL(fileURLWithPath: "/tmp/cache", isDirectory: true)
        let deleted = URL(fileURLWithPath: "/tmp/cache/", isDirectory: true)
        let kept = URL(fileURLWithPath: "/tmp/other-cache", isDirectory: true)
        let snapshot = ScanSnapshot(
            findings: [
                StorageFinding(
                    kind: .browserCaches,
                    domain: .otherCaches,
                    bytes: 100,
                    itemCount: 2,
                    safety: .safe,
                    examples: [],
                    filePaths: [scanned, kept]
                )
            ],
            scannedItemCount: 2,
            duration: .seconds(1)
        )
        let viewModel = DashboardViewModel(
            scanner: FixedSnapshotScanner(snapshot: snapshot),
            permissionHandler: StubPermissionHandler(statuses: allAccessibleStatuses),
            cleanupService: StubCleanupService(reclaimedBytesByURL: [deleted: 40])
        )
        await loadSnapshot(in: viewModel)

        _ = await viewModel.deleteFiles([deleted])

        XCTAssertEqual(viewModel.snapshot?.findings.first?.filePaths, [kept])
        XCTAssertEqual(viewModel.snapshot?.findings.first?.itemCount, 1)
    }

    func testPartialSystemJunkCleanupPrunesDeletedPathsAndLeavesPermissionFailures() async {
        let removed = URL(fileURLWithPath: "/Users/test/Library/Caches/StaleApp", isDirectory: true)
        let denied = URL(fileURLWithPath: "/Users/test/Library/Caches/LockedApp", isDirectory: true)
        let finding = StorageFinding(
            kind: .orphanedAppCaches,
            domain: .systemJunk,
            bytes: 100,
            itemCount: 2,
            safety: .safe,
            examples: [],
            filePaths: [removed, denied],
            pathBytes: [removed: 40, denied: 60]
        )
        let viewModel = makeViewModel(
            finding: finding,
            cleanupService: PartialFailureCleanupService(
                deletedBytesByURL: [removed: 40],
                failedURLs: [denied]
            )
        )
        await loadSnapshot(in: viewModel)

        let result = await viewModel.deleteFiles([removed, denied])

        XCTAssertEqual(result.deletedItems.map(\.originalURL), [removed])
        XCTAssertEqual(result.failedURLs.map(\.0), [denied])
        XCTAssertEqual(viewModel.snapshot?.findings.first?.filePaths, [denied])
        XCTAssertEqual(viewModel.snapshot?.findings.first?.itemCount, 1)
        XCTAssertEqual(viewModel.snapshot?.findings.first?.bytes, 60)
        XCTAssertEqual(viewModel.snapshot?.findings.first?.pathBytes, [denied: 60])
    }

    func testDeleteRunsCleanupInsideHomeFolderAccessScope() async {
        let removed = URL(fileURLWithPath: "/Users/test/Library/Caches/SafeCache", isDirectory: true)
        let permissionHandler = RecordingPermissionHandler()
        let cleanupService = ScopeCheckingCleanupService(permissionHandler: permissionHandler)
        let viewModel = DashboardViewModel(
            scanner: FixedSnapshotScanner(snapshot: ScanSnapshot(
                findings: [
                    StorageFinding(
                        kind: .browserCaches,
                        domain: .browserData,
                        bytes: 40,
                        itemCount: 1,
                        safety: .safe,
                        examples: [],
                        filePaths: [removed],
                        pathBytes: [removed: 40]
                    )
                ],
                scannedItemCount: 1,
                duration: .seconds(1)
            )),
            permissionHandler: permissionHandler,
            cleanupService: cleanupService
        )
        await loadSnapshot(in: viewModel)
        let accessCountBeforeCleanup = permissionHandler.beginAccessCount

        _ = await viewModel.deleteFiles([removed])

        XCTAssertEqual(permissionHandler.beginAccessCount, accessCountBeforeCleanup + 1)
        XCTAssertTrue(cleanupService.deletedWhileAccessWasActive)
        XCTAssertFalse(permissionHandler.isAccessActive)
    }

    func testCLIRemovalKeepsHomeFolderAccessActiveUntilTrashMoveFinishes() async {
        let removed = URL(fileURLWithPath: "/Users/test/.opencode/bin/opencode")
        let permissionHandler = RecordingPermissionHandler()
        let observation = ScopeObservation()
        let cliService = CLIRemovalService(
            locateBrew: { nil },
            runCommand: { _, _ in .init(exitCode: 0, output: "") },
            measure: { _ in 40 },
            trashItem: { _ in observation.record(permissionHandler.isAccessActive) },
            homebrewLinkDirectories: { [] },
            symlinks: { _ in [] },
            danglingDestination: { _ in nil },
            removeSymlink: { _ in },
            isExecutable: { _ in false },
            itemExists: { _ in false },
            userBinDirectories: { [] }
        )
        let viewModel = DashboardViewModel(
            scanner: FixedSnapshotScanner(snapshot: ScanSnapshot(
                findings: [StorageFinding(
                    kind: .cliApps,
                    domain: .cliTooling,
                    bytes: 40,
                    itemCount: 1,
                    safety: .review,
                    examples: [],
                    filePaths: [removed]
                )],
                scannedItemCount: 1,
                duration: .seconds(1)
            )),
            permissionHandler: permissionHandler,
            cliRemovalService: cliService
        )
        await loadSnapshot(in: viewModel)
        let accessCountBeforeRemoval = permissionHandler.beginAccessCount

        let result = await viewModel.removeCLIPrograms([removed])

        XCTAssertEqual(result.deletedItems.map(\.originalURL), [removed])
        XCTAssertEqual(permissionHandler.beginAccessCount, accessCountBeforeRemoval + 1)
        XCTAssertTrue(observation.wasActive)
        XCTAssertFalse(permissionHandler.isAccessActive)
    }

    func testEmulatorCleanupReconcilesPathBackedDashboardFindingsAndHistory() async {
        let pack = URL(fileURLWithPath: "/Users/test/Library/Developer/Xcode/iOS DeviceSupport/26.0")
        let store = SpyHistoryStore()
        let viewModel = makeViewModel(
            finding: StorageFinding(
                kind: .iosDeviceSupport,
                domain: .appleDevelopment,
                bytes: 5_000,
                itemCount: 1,
                safety: .review,
                examples: [],
                filePaths: [pack]
            ),
            historyStore: store
        )
        await loadSnapshot(in: viewModel)
        let image = EmulatorImage(
            id: pack.path,
            platform: .iosDeviceSupport,
            title: "iOS 26.0",
            versionLabel: "26.0",
            key: VersionKey.parse("26.0"),
            bytes: 5_000,
            detail: "Build 23A",
            removal: .trashDirectory(pack),
            isRemovable: true,
            lastUsed: nil
        )

        await viewModel.reconcileEmulatorCleanup(
            EmulatorCleanupResult(removedIDs: [image.id], totalBytesReclaimed: 5_000, failures: []),
            removedImages: [image]
        )

        XCTAssertTrue(viewModel.snapshot?.findings.isEmpty ?? false)
        XCTAssertEqual(store.recordedCleanups.first?.first?.kind, .iosDeviceSupport)
        XCTAssertEqual(store.recordedCleanups.first?.first?.bytesReclaimed, 5_000)
        XCTAssertEqual(store.recordedCleanups.first?.first?.samplePaths, [pack])
    }

    func testSimctlDeviceCleanupRecordsHistoryWithoutTrashPath() async {
        let store = SpyHistoryStore()
        let viewModel = makeViewModel(
            finding: StorageFinding(
                kind: .xcodeArtifacts,
                domain: .appleDevelopment,
                bytes: 9_500,
                itemCount: 1,
                safety: .review,
                examples: [],
                filePaths: []
            ),
            historyStore: store
        )
        await loadSnapshot(in: viewModel)
        let image = EmulatorImage(
            id: "A01F28DA-DDAC-446E-B66B-8F7D47A7FDF0",
            platform: .simulatorDevices,
            title: "iPhone 17 Pro",
            versionLabel: "iOS 26.5",
            key: VersionKey.parse("26.5"),
            bytes: 9_500,
            detail: "Runtime: iOS 26.5",
            removal: .simctlDevice(udid: "A01F28DA-DDAC-446E-B66B-8F7D47A7FDF0"),
            isRemovable: true,
            lastUsed: nil
        )

        await viewModel.reconcileEmulatorCleanup(
            EmulatorCleanupResult(removedIDs: [image.id], totalBytesReclaimed: 9_500, failures: []),
            removedImages: [image]
        )

        XCTAssertEqual(store.recordedCleanups.first?.first?.kind, .xcodeArtifacts)
        XCTAssertEqual(store.recordedCleanups.first?.first?.bytesReclaimed, 9_500)
        XCTAssertEqual(store.recordedCleanups.first?.first?.itemCount, 1)
        XCTAssertEqual(store.recordedCleanups.first?.first?.samplePaths, [])
    }

    func testDockerCleanupRecordsPermanentRemovalInAuditHistory() async {
        let store = SpyHistoryStore()
        let viewModel = makeViewModel(
            finding: StorageFinding(
                kind: .dockerArtifacts,
                domain: .containers,
                bytes: 90_000,
                itemCount: 3,
                safety: .review,
                examples: [],
                filePaths: []
            ),
            historyStore: store
        )
        await loadSnapshot(in: viewModel)

        await viewModel.reconcileDockerCleanup(
            DockerCleanupEvent(bytesReclaimed: 64_000, itemCount: 1)
        )

        XCTAssertEqual(store.recordedCleanups.first?.first?.kind, .dockerArtifacts)
        XCTAssertEqual(store.recordedCleanups.first?.first?.bytesReclaimed, 64_000)
        XCTAssertEqual(store.recordedCleanups.first?.first?.itemCount, 1)
        XCTAssertEqual(store.recordedCleanups.first?.first?.samplePaths, [])
    }

    private func makeViewModel(
        finding: StorageFinding,
        cliSizes: [URL: Int64] = [:],
        cleanupService: CleanupService = StubCleanupService(reclaimedBytesByURL: [:]),
        historyStore: SpyHistoryStore? = nil
    ) -> DashboardViewModel {
        DashboardViewModel(
            scanner: FixedSnapshotScanner(snapshot: ScanSnapshot(
                findings: [finding],
                scannedItemCount: finding.itemCount,
                duration: .seconds(1)
            )),
            permissionHandler: StubPermissionHandler(statuses: allAccessibleStatuses),
            cleanupService: cleanupService,
            cliRemovalService: cliRemovalService(sizes: cliSizes),
            historyStore: historyStore
        )
    }

    private func cliRemovalService(sizes: [URL: Int64]) -> CLIRemovalService {
        CLIRemovalService(
            locateBrew: { nil },
            runCommand: { _, _ in .init(exitCode: 0, output: "") },
            measure: { sizes[$0] ?? 0 },
            trashItem: { _ in },
            homebrewLinkDirectories: { [] },
            symlinks: { _ in [] },
            danglingDestination: { _ in nil },
            removeSymlink: { _ in },
            isExecutable: { _ in false },
            itemExists: { _ in false },
            userBinDirectories: { [] }
        )
    }

    private func loadSnapshot(in viewModel: DashboardViewModel) async {
        viewModel.startScan()
        for _ in 0..<20 where viewModel.phase != .results {
            await Task.yield()
        }
    }
}

private struct PartialFailureCleanupService: CleanupService {
    let deletedBytesByURL: [URL: Int64]
    let failedURLs: [URL]

    func delete(urls: [URL]) async -> CleanupResult {
        let failedSet = Set(failedURLs)
        let deletedItems = urls.compactMap { url -> DeletedItem? in
            guard !failedSet.contains(url) else { return nil }
            return DeletedItem(originalURL: url, bytesReclaimed: deletedBytesByURL[url] ?? 0)
        }
        return CleanupResult(
            deletedURLs: deletedItems.map(\.originalURL),
            deletedItems: deletedItems,
            failedURLs: failedURLs.map {
                ($0, CleanupError.deletionFailed($0, CocoaError(.fileWriteNoPermission)))
            },
            totalBytesReclaimed: deletedItems.reduce(Int64(0)) { $0 + $1.bytesReclaimed }
        )
    }
}

private final class RecordingPermissionHandler: @unchecked Sendable, StoragePermissionHandling {
    private let lock = NSLock()
    private var active = false
    private var accessCount = 0

    var isAccessActive: Bool {
        lock.withLock { active }
    }

    var beginAccessCount: Int {
        lock.withLock { accessCount }
    }

    func currentStatuses() -> [StoragePermissionStatus] {
        allAccessibleStatuses
    }

    func beginHomeFolderAccess() -> SecurityScopedResourceAccess? {
        lock.withLock {
            accessCount += 1
            active = true
        }
        return SecurityScopedResourceAccess { [weak self] in
            self?.lock.withLock {
                self?.active = false
            }
        }
    }
}

private final class ScopeCheckingCleanupService: @unchecked Sendable, CleanupService {
    private let permissionHandler: RecordingPermissionHandler
    private let lock = NSLock()
    private var wasActive = false

    var deletedWhileAccessWasActive: Bool {
        lock.withLock { wasActive }
    }

    init(permissionHandler: RecordingPermissionHandler) {
        self.permissionHandler = permissionHandler
    }

    func delete(urls: [URL]) async -> CleanupResult {
        lock.withLock {
            wasActive = permissionHandler.isAccessActive
        }
        let deletedItems = urls.map { DeletedItem(originalURL: $0, bytesReclaimed: 40) }
        return CleanupResult(
            deletedURLs: urls,
            deletedItems: deletedItems,
            failedURLs: [],
            totalBytesReclaimed: 40
        )
    }
}

private final class ScopeObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false

    var wasActive: Bool { lock.withLock { active } }

    func record(_ value: Bool) {
        lock.withLock { active = value }
    }
}
