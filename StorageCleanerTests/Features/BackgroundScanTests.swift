import XCTest
@testable import StorageCleaner

/// A scan runs in the background: screens it doesn't cover stay usable, and nothing the user does
/// meanwhile is lost.
@MainActor
final class BackgroundScanTests: XCTestCase {
    private let scanner = ManualScanner()

    func testTargetedScanLeavesOtherScreensAlone() async {
        let viewModel = makeViewModel()
        await completeScan(of: [.screenshots], on: viewModel, findings: [finding(.screenshots)])

        viewModel.startScan(for: [.cliApps])

        XCTAssertEqual(viewModel.phase(for: [.cliApps]), .scanning)
        XCTAssertEqual(viewModel.phase(for: [.screenshots, .screenRecordings]), .results)
        XCTAssertFalse(viewModel.isFullScanRunning)
    }

    func testScreensWithoutResultsStayReadyToScanDuringAnotherScan() {
        let viewModel = makeViewModel()
        viewModel.startScan(for: [.cliApps])

        XCTAssertEqual(viewModel.phase(for: [.screenshots]), .idle)
    }

    func testFullScanCoversEveryScreen() {
        let viewModel = makeViewModel()
        viewModel.startScan()

        XCTAssertTrue(viewModel.isFullScanRunning)
        XCTAssertEqual(viewModel.phase(for: [.screenshots]), .scanning)
        XCTAssertFalse(viewModel.isQueued([.screenshots]))
    }

    func testScanAskedForDuringAnotherScanRunsNext() async {
        let viewModel = makeViewModel()
        viewModel.startScan(for: [.cliApps])
        viewModel.startScan(for: [.screenshots])

        XCTAssertTrue(viewModel.isQueued([.screenshots]))
        XCTAssertEqual(viewModel.phase(for: [.screenshots]), .scanning)
        await waitForScan(number: 1)
        XCTAssertEqual(scanner.requests, [[.cliApps]])

        scanner.complete(with: [finding(.cliApps)])
        await waitForScan(number: 2)

        XCTAssertEqual(scanner.requests, [[.cliApps], [.screenshots]])
        XCTAssertFalse(viewModel.isQueued([.screenshots]))
        XCTAssertEqual(viewModel.phase(for: [.cliApps]), .results)

        scanner.complete(with: [finding(.screenshots)])
        await wait { viewModel.phase == .results }
        XCTAssertEqual(Set(viewModel.snapshot?.findings.map(\.kind) ?? []), [.cliApps, .screenshots])
    }

    func testCancelAlsoDropsTheQueuedScan() async {
        let viewModel = makeViewModel()
        viewModel.startScan(for: [.cliApps])
        viewModel.startScan(for: [.screenshots])
        await waitForScan(number: 1)
        viewModel.cancelScan()

        XCTAssertEqual(viewModel.phase(for: [.screenshots]), .idle)
        XCTAssertFalse(viewModel.isQueued([.screenshots]))
        XCTAssertEqual(scanner.requests, [[.cliApps]])
    }

    func testCancellingAFullRescanKeepsTheEarlierResults() async {
        let viewModel = makeViewModel()
        await completeScan(of: nil, on: viewModel, findings: [finding(.screenshots)])

        viewModel.startScan()
        viewModel.cancelScan()

        XCTAssertEqual(viewModel.phase, .results)
        XCTAssertEqual(viewModel.snapshot?.findings.map(\.kind), [.screenshots])
    }

    func testItemsRemovedWhileScanningDontComeBackWithTheResults() async {
        let viewModel = makeViewModel()
        let removed = URL(filePath: "/tmp/background-scan/screenshots-a")
        await completeScan(of: nil, on: viewModel, findings: [finding(.screenshots)])

        viewModel.startScan()
        await waitForScan(number: 2)
        _ = await viewModel.deleteFiles([removed])
        // The scan measured the file before it was removed, so it still reports it.
        scanner.complete(with: [finding(.screenshots)])
        await wait { viewModel.phase == .results }

        let result = viewModel.snapshot?.findings.first
        XCTAssertEqual(result?.filePaths.map(\.lastPathComponent), ["screenshots-b"])
        XCTAssertEqual(result?.bytes, 100)
    }

    // MARK: - Helpers

    private func makeViewModel() -> DashboardViewModel {
        DashboardViewModel(
            scanner: scanner,
            permissionHandler: StubPermissionHandler(statuses: allAccessibleStatuses),
            cleanupService: RecordingOnlyCleanupService()
        )
    }

    private func completeScan(
        of kinds: [StorageFindingKind]?,
        on viewModel: DashboardViewModel,
        findings: [StorageFinding]
    ) async {
        if let kinds { viewModel.startScan(for: kinds) } else { viewModel.startScan() }
        await waitForScan(number: 1)
        scanner.complete(with: findings)
        await wait { viewModel.phase == .results }
    }

    /// A scan starts in its own task, so its stream exists only a moment after `startScan`.
    private func waitForScan(number: Int) async {
        await wait { self.scanner.requests.count == number }
    }

    private func wait(until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition())
    }

    private func finding(_ kind: StorageFindingKind) -> StorageFinding {
        let paths = ["a", "b"].map { URL(filePath: "/tmp/background-scan/\(kind.rawValue)-\($0)") }
        return StorageFinding(
            kind: kind,
            domain: .screenshots,
            bytes: 200,
            itemCount: paths.count,
            safety: .review,
            examples: [],
            filePaths: paths,
            pathBytes: Dictionary(uniqueKeysWithValues: paths.map { ($0, 100) })
        )
    }
}

/// Lets a test decide when each scan finishes.
private final class ManualScanner: StorageScanning, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<ScanEvent>.Continuation?
    private var requested: [Set<StorageFindingKind>?] = []

    var requests: [Set<StorageFindingKind>?] { lock.withLock { requested } }

    func scanEvents(for kinds: Set<StorageFindingKind>? = nil) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            lock.withLock {
                self.continuation = continuation
                requested.append(kinds)
            }
        }
    }

    func complete(with findings: [StorageFinding]) {
        let current = lock.withLock { continuation }
        current?.yield(.completed(ScanSnapshot(findings: findings, scannedItemCount: 1, duration: .zero)))
        current?.finish()
    }
}

/// Reports every URL as removed without touching the disk.
private struct RecordingOnlyCleanupService: CleanupService {
    func delete(urls: [URL]) async -> CleanupResult {
        CleanupResult(
            deletedURLs: urls,
            deletedItems: urls.map { DeletedItem(originalURL: $0, bytesReclaimed: 100) },
            failedURLs: [],
            totalBytesReclaimed: Int64(urls.count) * 100
        )
    }
}
