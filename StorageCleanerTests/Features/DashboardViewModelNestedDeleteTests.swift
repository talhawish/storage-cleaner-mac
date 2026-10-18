import XCTest
@testable import StorageCleaner

@MainActor
final class DashboardViewModelNestedDeleteTests: XCTestCase {
    func testDeletingNestedPathPrunesParentFindingBytesAndAudit() async {
        let parent = URL(filePath: "/tmp/DerivedData")
        let child = parent.appending(path: "ProjectBuild", directoryHint: .isDirectory)
        let snapshot = ScanSnapshot(
            findings: [
                StorageFinding(
                    kind: .xcodeArtifacts,
                    domain: .appleDevelopment,
                    bytes: 100,
                    itemCount: 1,
                    safety: .safe,
                    examples: [],
                    filePaths: [parent]
                )
            ],
            scannedItemCount: 1,
            duration: .seconds(1)
        )
        let store = NestedDeleteSpyHistoryStore()
        let viewModel = DashboardViewModel(
            scanner: NestedDeleteFixedSnapshotScanner(snapshot: snapshot),
            permissionHandler: NestedDeletePermissionHandler(),
            cleanupService: NestedDeleteCleanupService(reclaimedBytesByURL: [child: 40]),
            historyStore: store
        )

        viewModel.startScan()
        for _ in 0..<20 where viewModel.phase != .results {
            await Task.yield()
        }

        _ = await viewModel.deleteFiles([child])

        XCTAssertEqual(store.recordedCleanups.first, [
            CleanupAuditEntry(kind: .xcodeArtifacts, bytesReclaimed: 40, itemCount: 1, samplePaths: [child])
        ])
        let finding = viewModel.snapshot?.findings.first
        XCTAssertEqual(finding?.filePaths, [parent])
        XCTAssertEqual(finding?.bytes, 60)
        XCTAssertEqual(finding?.itemCount, 1)
    }

    func testDeletingAlreadyMissingPathStillRemovesItsScannedBytes() async {
        let gone = URL(filePath: "/tmp/DerivedData-gone")
        let kept = URL(filePath: "/tmp/DerivedData-kept")
        let viewModel = await makeLoadedViewModel(
            finding: StorageFinding(
                kind: .xcodeArtifacts,
                domain: .appleDevelopment,
                bytes: 100,
                itemCount: 2,
                safety: .safe,
                examples: [],
                filePaths: [gone, kept],
                pathBytes: [gone: 70, kept: 30]
            ),
            // The item vanished before cleanup, so the service reclaims 0 bytes for it.
            reclaimedBytesByURL: [gone: 0]
        )

        _ = await viewModel.deleteFiles([gone])

        let finding = viewModel.snapshot?.findings.first
        XCTAssertEqual(finding?.filePaths, [kept])
        XCTAssertEqual(finding?.bytes, 30)
    }

    func testDeletingInsideTrackedFolderShrinksThatFoldersRecordedSize() async {
        let parent = URL(filePath: "/tmp/DerivedData")
        let other = URL(filePath: "/tmp/Other")
        let child = parent.appending(path: "ProjectBuild", directoryHint: .isDirectory)
        let viewModel = await makeLoadedViewModel(
            finding: StorageFinding(
                kind: .xcodeArtifacts,
                domain: .appleDevelopment,
                bytes: 120,
                itemCount: 2,
                safety: .safe,
                examples: [],
                filePaths: [parent, other],
                pathBytes: [parent: 100, other: 20]
            ),
            reclaimedBytesByURL: [child: 40]
        )

        _ = await viewModel.deleteFiles([child])

        XCTAssertEqual(viewModel.snapshot?.findings.first?.pathBytes[parent], 60)
        XCTAssertEqual(viewModel.snapshot?.findings.first?.bytes, 80)
    }

    private func makeLoadedViewModel(
        finding: StorageFinding,
        reclaimedBytesByURL: [URL: Int64]
    ) async -> DashboardViewModel {
        let viewModel = DashboardViewModel(
            scanner: NestedDeleteFixedSnapshotScanner(
                snapshot: ScanSnapshot(findings: [finding], scannedItemCount: 1, duration: .seconds(1))
            ),
            permissionHandler: NestedDeletePermissionHandler(),
            cleanupService: NestedDeleteCleanupService(reclaimedBytesByURL: reclaimedBytesByURL),
            historyStore: NestedDeleteSpyHistoryStore()
        )
        viewModel.startScan()
        for _ in 0..<20 where viewModel.phase != .results {
            await Task.yield()
        }
        return viewModel
    }
}

private struct NestedDeleteFixedSnapshotScanner: StorageScanning {
    let snapshot: ScanSnapshot

    func scanEvents(for kinds: Set<StorageFindingKind>? = nil) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            continuation.yield(.completed(snapshot))
            continuation.finish()
        }
    }
}

private struct NestedDeletePermissionHandler: StoragePermissionHandling {
    func currentStatuses() -> [StoragePermissionStatus] {
        StoragePermissionScope.allCases.map { scope in
            StoragePermissionStatus(
                scope: scope,
                url: URL(filePath: "/Users/test/\(scope.rawValue)"),
                state: .accessible
            )
        }
    }

    func beginHomeFolderAccess() -> SecurityScopedResourceAccess? {
        // Stub token — the test scanner doesn't touch the filesystem,
        // and the dashboard's `ensureAccessAvailable()` only needs a
        // non-nil access probe to know it can proceed.
        SecurityScopedResourceAccess(
            url: URL(filePath: "/tmp/stub"),
            didStartAccessing: false
        )
    }
}

private struct NestedDeleteCleanupService: CleanupService {
    let reclaimedBytesByURL: [URL: Int64]

    func delete(urls: [URL]) async -> CleanupResult {
        let items = urls.map { DeletedItem(originalURL: $0, bytesReclaimed: reclaimedBytesByURL[$0] ?? 0) }
        let trash = urls.map { URL(filePath: "/tmp/Trash/\($0.lastPathComponent)") }
        let total = items.reduce(Int64(0)) { $0 + $1.bytesReclaimed }
        return CleanupResult(deletedURLs: trash, deletedItems: items, failedURLs: [], totalBytesReclaimed: total)
    }
}

@MainActor
private final class NestedDeleteSpyHistoryStore: ScanHistoryStore {
    private(set) var recordedCleanups: [[CleanupAuditEntry]] = []

    func recordCompletedScan(_ snapshot: ScanSnapshot, disk: ScanDiskSnapshot) {}

    func recordCleanupActions(_ entries: [CleanupAuditEntry], disk: ScanDiskSnapshot) {
        recordedCleanups.append(entries)
    }
}
