import SwiftUI
import XCTest
@testable import StorageCleaner

/// Tool actions (Docker prune, simctl delete), the request the view model builds from a mixed
/// selection, and the dashboard's gated, audited Quick Clean entry point.
@MainActor
final class QuickCleanActionTests: XCTestCase {
    private func deadSimulator(_ id: String) -> EmulatorImage {
        EmulatorImage(
            id: id,
            platform: .simulatorDevices,
            title: "iPhone \(id)",
            versionLabel: "16.0",
            key: VersionKey.parse("16.0"),
            bytes: 400,
            detail: "",
            removal: .simctlDevice(udid: id),
            isRemovable: true,
            lastUsed: nil,
            isUnavailable: true
        )
    }

    private func dockerService(recorder: CommandRecorder, failing: Set<String> = []) -> DockerService {
        DockerService(
            locateDocker: { URL(fileURLWithPath: "/usr/local/bin/docker") },
            isDockerDesktopInstalled: { true },
            runCommand: { _, arguments in
                let command = arguments.joined(separator: " ")
                await recorder.record(command)
                return failing.contains(command)
                    ? DockerService.CommandOutput(exitCode: 1, output: "Cannot connect to the Docker daemon")
                    : DockerService.CommandOutput(exitCode: 0, output: "Total reclaimed space: 1GB")
            }
        )
    }

    // MARK: - Performer

    func testPerformerRunsDockerPrunesAndReportsFailures() async {
        let recorder = CommandRecorder()
        let performer = QuickCleanActionPerformer(
            docker: dockerService(recorder: recorder, failing: ["image prune --force"]),
            emulators: FakeEmulatorService(failingIDs: [])
        )

        let outcomes = await performer.perform([
            QuickCleanActionRequest(action: .dockerBuildCache, estimatedBytes: 900),
            QuickCleanActionRequest(action: .dockerDanglingImages, estimatedBytes: 100)
        ], skippingTrash: false)

        let commands = await recorder.commands
        XCTAssertEqual(commands, ["builder prune --force", "image prune --force"])
        XCTAssertEqual(outcomes.map(\.reclaimedBytes), [900, 0])
        XCTAssertNil(outcomes[0].failureMessage)
        XCTAssertEqual(outcomes[1].failureMessage, "Cannot connect to the Docker daemon")
    }

    func testPerformerDeletesSimulatorsInOneBatch() async {
        let emulators = FakeEmulatorService(failingIDs: ["b"])
        let performer = QuickCleanActionPerformer(docker: .demo(), emulators: emulators)

        let outcomes = await performer.perform([
            QuickCleanActionRequest(action: .removeDevice(deadSimulator("a")), estimatedBytes: 400),
            QuickCleanActionRequest(action: .removeDevice(deadSimulator("b")), estimatedBytes: 400)
        ], skippingTrash: false)

        XCTAssertEqual(emulators.removeCallCount, 1)
        XCTAssertEqual(outcomes.map(\.succeeded), [true, false])
        XCTAssertEqual(outcomes[1].failureMessage, "simctl refused")
    }

    func testAndroidDevicesGoToTheTrashUnlessTheUserSkipsIt() async {
        let folder = URL(fileURLWithPath: "/nonexistent/Pixel.avd")
        let device = EmulatorImage(
            id: folder.path,
            platform: .androidVirtualDevice,
            title: "Pixel",
            versionLabel: "API 35",
            key: VersionKey.parse("API 35"),
            bytes: 10,
            detail: "",
            removal: .androidVirtualDevice(folder: folder, descriptor: nil),
            isRemovable: true,
            lastUsed: nil
        )
        let emulators = FakeEmulatorService(failingIDs: [])
        let performer = QuickCleanActionPerformer(docker: .demo(), emulators: emulators)
        let request = QuickCleanActionRequest(action: .removeDevice(device), estimatedBytes: 10)

        let trashed = QuickCleanOutcome(
            files: .empty,
            actions: await performer.perform([request], skippingTrash: false)
        )
        XCTAssertEqual([trashed.freedBytes, trashed.trashedBytes], [0, 10])
        XCTAssertEqual([trashed.freedCount, trashed.trashedCount], [0, 1])
        XCTAssertEqual(emulators.skippingTrashCount, 0)

        let deleted = QuickCleanOutcome(
            files: .empty,
            actions: await performer.perform([request], skippingTrash: true)
        )
        XCTAssertEqual([deleted.freedBytes, deleted.trashedBytes], [10, 0])
        XCTAssertEqual(emulators.skippingTrashCount, 1)
    }

    // MARK: - View model

    private func mixedScan() -> QuickCleanScan {
        let file = QuickCleanItem(url: URL(fileURLWithPath: "/tmp/cache"), bytes: 10)
        let docker = QuickCleanItem(target: .action(.dockerBuildCache), bytes: 50, title: "Build cache", detail: "")
        let venv = QuickCleanItem(url: URL(fileURLWithPath: "/tmp/app/.venv"), bytes: 30)
        func category(_ id: String, _ safety: CleanupSafety, _ items: [QuickCleanItem]) -> QuickCleanCategory {
            QuickCleanCategory(
                id: id,
                name: id,
                summary: "",
                icon: "doc",
                tint: .accentColor,
                domain: .otherCaches,
                safety: safety,
                items: items
            )
        }
        return QuickCleanScan(categories: [
            category("caches", .safe, [file]),
            category("docker", .safe, [docker]),
            category("envs", .review, [venv]),
            category("empty", .safe, [])
        ])
    }

    func testReviewPreselectsSafeItemsAndSplitsRequest() {
        let viewModel = QuickCleanViewModel(onClean: { _, _ in .empty })
        viewModel.setScanResultForTesting(mixedScan())

        XCTAssertEqual(viewModel.totalSelectedBytes, 60, "review-first environments are not preselected")
        let request = viewModel.selectedRequest()
        XCTAssertEqual(request.urls, [URL(fileURLWithPath: "/tmp/cache")])
        XCTAssertEqual(request.actions, [QuickCleanActionRequest(action: .dockerBuildCache, estimatedBytes: 50)])
    }

    func testFewCategoriesStartExpandedAndCollapsingTheLastOneStaysCollapsed() throws {
        let viewModel = QuickCleanViewModel(onClean: { _, _ in .empty })
        viewModel.setScanResultForTesting(mixedScan())
        let categories = viewModel.populatedCategories
        XCTAssertTrue(categories.allSatisfy(viewModel.isExpanded))

        categories.forEach(viewModel.toggleExpansion)
        XCTAssertTrue(categories.allSatisfy { !viewModel.isExpanded($0) }, "collapsing all must not re-expand all")

        let first = try XCTUnwrap(categories.first)
        viewModel.toggleExpansion(first)
        XCTAssertTrue(viewModel.isExpanded(first))
    }

    func testManyCategoriesStartCollapsed() {
        let categories = (0...QuickCleanViewModel.expandAllCategoryLimit).map { index in
            QuickCleanCategory(
                id: "c\(index)",
                name: "c\(index)",
                summary: "",
                icon: "doc",
                tint: .accentColor,
                domain: .otherCaches,
                safety: .safe,
                items: [QuickCleanItem(url: URL(fileURLWithPath: "/tmp/c\(index)"), bytes: 1)]
            )
        }
        let viewModel = QuickCleanViewModel(onClean: { _, _ in .empty })
        viewModel.setScanResultForTesting(QuickCleanScan(categories: categories))
        XCTAssertTrue(viewModel.expandedCategoryIDs.isEmpty)
    }

    func testFailureSummaryCoversActionsAndGate() {
        let failed = QuickCleanOutcome(files: .empty, actions: [
            QuickCleanActionOutcome(action: .dockerBuildCache, reclaimedBytes: 0, failureMessage: "daemon stopped")
        ])
        XCTAssertEqual(QuickCleanViewModel.failureSummary(for: failed), "1 item could not be cleaned. daemon stopped")
        XCTAssertNotNil(QuickCleanViewModel.failureSummary(for: .empty), "a gated run says nothing was cleaned")
        let succeeded = QuickCleanOutcome(files: .empty, actions: [
            QuickCleanActionOutcome(action: .dockerBuildCache, reclaimedBytes: 5, failureMessage: nil)
        ])
        XCTAssertNil(QuickCleanViewModel.failureSummary(for: succeeded))
    }

    // MARK: - Dashboard

    func testDashboardQuickCleanRunsActionsAndRecordsAudit() async {
        let store = SpyHistoryStore()
        let viewModel = DashboardViewModel(
            scanner: ImmediateScanner(),
            permissionHandler: StubPermissionHandler(statuses: []),
            cleanupService: StubCleanupService(reclaimedBytesByURL: [:]),
            quickCleanSources: QuickCleanSources.none,
            historyStore: store
        )
        let performer = StubPerformer()

        let outcome = await viewModel.quickClean(
            QuickCleanRequest(urls: [], actions: [
                QuickCleanActionRequest(action: .dockerBuildCache, estimatedBytes: 700),
                QuickCleanActionRequest(action: .removeDevice(deadSimulator("a")), estimatedBytes: 400)
            ]),
            performer: performer
        )

        XCTAssertEqual(outcome.freedBytes, 1_100)
        let entries = store.recordedCleanups.flatMap { $0 }
        XCTAssertEqual(entries.map(\.kind), [.dockerArtifacts, .xcodeArtifacts])
        XCTAssertEqual(entries.map(\.bytesReclaimed), [700, 400])
    }

    func testDashboardQuickCleanIgnoresEmptyRequests() async {
        let viewModel = DashboardViewModel(scanner: ImmediateScanner(), quickCleanSources: QuickCleanSources.none)
        let outcome = await viewModel.quickClean(QuickCleanRequest(urls: [], actions: []), performer: StubPerformer())
        XCTAssertEqual(outcome.cleanedCount, 0)
        XCTAssertEqual(outcome.failedCount, 0)
    }
}

// MARK: - Fakes

private actor CommandRecorder {
    private(set) var commands: [String] = []
    func record(_ command: String) { commands.append(command) }
}

private struct StubPerformer: QuickCleanActionPerforming {
    func perform(_ requests: [QuickCleanActionRequest], skippingTrash: Bool) async -> [QuickCleanActionOutcome] {
        requests.map { QuickCleanActionOutcome(
            action: $0.action,
            reclaimedBytes: $0.estimatedBytes,
            failureMessage: nil
        ) }
    }
}

private final class FakeEmulatorService: @unchecked Sendable, EmulatorsServicing {
    private let failingIDs: Set<String>
    private let lock = NSLock()
    private var calls = 0
    private var skips = 0

    init(failingIDs: Set<String>) {
        self.failingIDs = failingIDs
    }

    var removeCallCount: Int { lock.withLock { calls } }
    var skippingTrashCount: Int { lock.withLock { skips } }

    var skippingTrash: any EmulatorsServicing {
        lock.withLock { skips += 1 }
        return self
    }

    func discover() async -> [EmulatorImage] { [] }

    func measuringRemainingSizes(in images: [EmulatorImage]) -> [EmulatorImage] { images }

    func remove(_ images: [EmulatorImage]) async -> EmulatorCleanupResult {
        lock.withLock { calls += 1 }
        let removed = images.filter { !failingIDs.contains($0.id) }
        return EmulatorCleanupResult(
            removedIDs: removed.map(\.id),
            totalBytesReclaimed: removed.reduce(0) { $0 + $1.bytes },
            failures: images.filter { failingIDs.contains($0.id) }.map { .init(id: $0.id, message: "simctl refused") }
        )
    }
}
