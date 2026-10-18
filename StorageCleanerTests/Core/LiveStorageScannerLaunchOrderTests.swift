import Foundation
import XCTest
@testable import StorageCleaner

/// Long-running scanners (the whole-Home discovery walk) must start in the
/// first concurrency window so they overlap everything else, while progress
/// and findings stay keyed to each scanner's list position.
final class LiveStorageScannerLaunchOrderTests: XCTestCase {
    private actor LaunchRecorder {
        private(set) var started: [StorageFindingKind] = []

        func record(_ kind: StorageFindingKind) {
            started.append(kind)
        }
    }

    private struct RecordingScanner: StorageCategoryScanning {
        let kind: StorageFindingKind
        let launchPriority: ScanLaunchPriority
        let recorder: LaunchRecorder

        var title: String { kind.title }

        func scan() async -> CategoryScanResult {
            await recorder.record(kind)
            try? await Task.sleep(for: .milliseconds(5))
            return CategoryScanResult(finding: nil, inspectedItemCount: 1, message: "None")
        }
    }

    private func scanners(
        longRunningIndices: Set<Int>,
        recorder: LaunchRecorder
    ) -> [any StorageCategoryScanning] {
        StorageFindingKind.allCases.prefix(14).enumerated().map { index, kind in
            RecordingScanner(
                kind: kind,
                launchPriority: longRunningIndices.contains(index) ? .longRunning : .standard,
                recorder: recorder
            )
        }
    }

    func testLaunchOrderPutsLongRunningScannersFirstAndKeepsListOrderOtherwise() {
        let list = scanners(longRunningIndices: [9, 12], recorder: LaunchRecorder())

        XCTAssertEqual(
            LiveStorageScanner.launchOrder(of: list),
            [9, 12, 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 13]
        )
    }

    func testLongRunningScannerStartsInTheFirstWindowWithoutReorderingProgress() async {
        let recorder = LaunchRecorder()
        let list = scanners(longRunningIndices: [12], recorder: recorder)
        let longRunningKind = list[12].kind

        var firstProgress: [ScannerProgress]?
        var lastProgress: [ScannerProgress] = []
        for await event in LiveStorageScanner(scanners: list).scanEvents() {
            if case let .progress(_, _, _, scannerProgress) = event {
                firstProgress = firstProgress ?? scannerProgress
                lastProgress = scannerProgress
            }
        }

        // The first progress event is emitted right after the initial window
        // launches, so it shows exactly which scanners started first.
        let initialWindow = firstProgress ?? []
        XCTAssertEqual(initialWindow.filter { $0.state == .scanning }.count, LiveStorageScanner.maxConcurrentScanners)
        XCTAssertEqual(
            initialWindow.first { $0.kind == longRunningKind }?.state,
            .scanning,
            "the long-running scanner must not wait behind the scanners listed before it"
        )
        let started = await recorder.started
        XCTAssertEqual(started.count, list.count)
        XCTAssertEqual(lastProgress.map(\.kind), list.map(\.kind), "progress stays in list order")
    }

    func testHomeDiscoveryScannersAreLongRunningThroughSecurityScope() {
        let cache = HomeStorageDiscoveryCache()
        let handler = StubPermissionHandler(statuses: [])

        XCTAssertEqual(LargeFolderScanner(discoveryCache: cache).launchPriority, .longRunning)
        XCTAssertEqual(LocalAIModelScanner(discoveryCache: cache).launchPriority, .longRunning)
        XCTAssertEqual(
            SecurityScopedCategoryScanner(
                scanner: LocalAIModelScanner(discoveryCache: cache),
                permissionHandler: handler
            ).launchPriority,
            .longRunning
        )
        XCTAssertEqual(JunkFileScanner(collector: FileSystemCollector()).launchPriority, .standard)
    }
}
