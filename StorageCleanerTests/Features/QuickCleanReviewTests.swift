import XCTest
@testable import StorageCleaner

/// What the review list offers and what it selects for the user.
@MainActor
final class QuickCleanReviewTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: "Review-\(UUID().uuidString)")

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeFolder(_ name: String, kilobytes: Int = 8) throws -> URL {
        let folder = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: kilobytes * 1_024).write(to: folder.appending(path: "data.bin"))
        return folder
    }

    private func option(
        _ id: String,
        safety: CleanupSafety = .safe,
        paths: [URL] = [],
        source: CleanupOption.Source = .paths
    ) -> CleanupOption {
        CleanupOption(
            id: id,
            name: id,
            description: "",
            icon: "doc",
            iconColor: "blue",
            domain: .otherCaches,
            safety: safety,
            paths: paths.map(\.path),
            isSafeByDefault: safety == .safe,
            category: .caches,
            storageKind: .junkFiles,
            source: source
        )
    }

    private func androidDevice(_ name: String, bytes: Int64 = 1_000_000, running: Bool = false) -> EmulatorImage {
        let folder = root.appending(path: "\(name).avd")
        return EmulatorImage(
            id: folder.path,
            platform: .androidVirtualDevice,
            title: name,
            versionLabel: "API 35",
            key: VersionKey.parse("API 35"),
            bytes: bytes,
            detail: "",
            removal: .androidVirtualDevice(folder: folder, descriptor: nil),
            isRemovable: !running,
            lastUsed: nil
        )
    }

    private func reviewedViewModel(_ scan: QuickCleanScan) -> QuickCleanViewModel {
        let viewModel = QuickCleanViewModel(onClean: { _, _ in .empty })
        viewModel.setScanResultForTesting(scan)
        return viewModel
    }

    // MARK: - What is listed and selected

    func testOptionsThatAreOffAreListedButNeverSelected() async throws {
        let enabled = try makeFolder("enabled")
        let disabled = try makeFolder("disabled", kilobytes: 64)
        let options = [option("on", paths: [enabled]), option("off", paths: [disabled])]

        let everything = await QuickCleanScanner(options: options, enabledIDs: ["on"], scope: .everything).scan()
        let viewModel = reviewedViewModel(everything)

        XCTAssertEqual(viewModel.enabledCategories.map(\.id), ["on"])
        XCTAssertEqual(viewModel.otherCategories.map(\.id), ["off"])
        XCTAssertEqual(viewModel.selectedRequest().urls.map(\.lastPathComponent), ["enabled"])

        let enabledOnly = await QuickCleanScanner(options: options, enabledIDs: ["on"]).scan()
        XCTAssertEqual(enabledOnly.categories.map(\.id), ["on"])
    }

    func testItemsInUseAreNamedAndLeftForAnExplicitChoice() async throws {
        let busy = try makeFolder("busy")
        let free = try makeFolder("free")
        var sources = QuickCleanSources.none
        sources.openFileHolders = { urls in
            Dictionary(uniqueKeysWithValues: urls.filter { $0.lastPathComponent == "busy" }.map { ($0, "gradle") })
        }
        let scan = await QuickCleanScanner(
            options: [option("caches", paths: [busy, free])],
            enabledIDs: ["caches"],
            sources: sources
        ).scan()
        let viewModel = reviewedViewModel(scan)
        let category = try XCTUnwrap(viewModel.enabledCategories.first)
        let busyItem = try XCTUnwrap(category.items.first { $0.inUseBy != nil })

        XCTAssertEqual(busyItem.inUseBy, "gradle")
        XCTAssertFalse(viewModel.isSelected(busyItem.target))
        viewModel.selectAll()
        XCTAssertFalse(viewModel.isSelected(busyItem.target))
        XCTAssertTrue(viewModel.isCategoryFullySelected(category))

        viewModel.toggle(busyItem.target)
        XCTAssertEqual(viewModel.totalSelectedItems, 2)
        viewModel.toggleCategory(category)
        XCTAssertFalse(viewModel.hasSelection, "deselecting a category clears items picked by hand too")
    }

    func testCategoryWithOnlyItemsInUseCanStillBeSelected() {
        var item = QuickCleanItem(url: root, bytes: 1)
        item.inUseBy = "node"
        let category = QuickCleanCategory(
            id: "c",
            name: "c",
            summary: "",
            icon: "doc",
            tint: .accentColor,
            domain: .otherCaches,
            safety: .safe,
            items: [item]
        )
        let viewModel = reviewedViewModel(QuickCleanScan(categories: [category]))
        XCTAssertFalse(viewModel.hasSelection)
        viewModel.toggleCategory(category)
        XCTAssertTrue(viewModel.isCategoryFullySelected(category))
        viewModel.selectRecommended()
        XCTAssertFalse(viewModel.hasSelection)
    }

    func testScanReportsProjectsInUse() async {
        var sources = QuickCleanSources.none
        let project = URL(fileURLWithPath: "/work/app")
        sources.buildOutput = { .init(inUseCheckouts: [project]) }
        let scan = await QuickCleanScanner(
            options: [option("builds", source: .projectBuildOutput(.regenerable))],
            enabledIDs: ["builds"],
            sources: sources
        ).scan()
        XCTAssertEqual(scan.projectsInUse, [project])
    }

    // MARK: - Devices

    func testDevicesAreOfferedOnceAndDoNotCountTheirSnapshotsTwice() async throws {
        let snapshots = root.appending(path: "Pixel.avd/snapshots", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        try Data(count: 64 * 1_024).write(to: snapshots.appending(path: "ram.bin"))
        let devices = [
            androidDevice("Pixel"),
            androidDevice("Running", running: true),
            androidDevice("Empty", bytes: 0)
        ]
        var sources = QuickCleanSources.none
        sources.emulators = { devices }
        sources.androidStudioPaths = { [snapshots] }

        let scan = await QuickCleanScanner(
            options: [
                option("snapshots", source: .androidStudio),
                option("devices", safety: .review, source: .simulatorsAndEmulators),
                option("dead", source: .unavailableSimulators)
            ],
            enabledIDs: ["snapshots", "devices", "dead"],
            sources: sources
        ).scan()

        let offered = scan.categories.first { $0.id == "devices" }?.items ?? []
        XCTAssertEqual(offered.map(\.title), ["Pixel · API 35"])
        XCTAssertEqual(scan.totalBytes, 1_000_000, "the snapshot is part of the device's own size")
        XCTAssertEqual(reviewedViewModel(scan).totalSelectedItems, 1, "only the snapshot is preselected")
    }

    // MARK: - Confirming

    func testCleanupPassesTheTrashChoiceAndPublishesProgress() async throws {
        let step = CleanupProgress(phase: .permanentlyDeleting, completedCount: 1, totalCount: 2)
        var received: QuickCleanRequest?
        let viewModel = QuickCleanViewModel(onClean: { request, progress in
            received = request
            progress(step)
            return .empty
        })
        let folder = try makeFolder("cache")
        let scan = await QuickCleanScanner(options: [option("c", paths: [folder])], enabledIDs: ["c"]).scan()
        viewModel.setScanResultForTesting(scan)
        viewModel.performCleanup(skippingTrash: true)
        for _ in 0..<200 where viewModel.phase != .success || viewModel.cleanupProgress == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(received?.skipsTrash, true)
        XCTAssertEqual(viewModel.cleanupProgress, step)
    }
}
