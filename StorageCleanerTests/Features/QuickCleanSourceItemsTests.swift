import SwiftUI
import XCTest
@testable import StorageCleaner

/// The dynamic Quick Clean categories: inactive project artifacts, Docker, simulators, Android
/// Studio, and the overlap filter that keeps every byte in one item.
final class QuickCleanSourceItemsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "QuickCleanSourceItems-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Projects

    private func makeNodeProject(named name: String, lastModified: Date) throws -> ProjectInfo {
        let project = root.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: project.appending(path: "node_modules/pkg"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: project.appending(path: "dist"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project.appending(path: "package.json"))
        try Data(count: 20_000).write(to: project.appending(path: "node_modules/pkg/index.js"))
        try Data(count: 10_000).write(to: project.appending(path: "dist/bundle.js"))
        try Data(count: 5_000).write(to: project.appending(path: "index.js"))
        return ProjectInfo(
            name: name,
            path: project,
            technology: .nodeJS,
            lastModifiedDate: lastModified,
            totalSize: 35_000,
            childProjectCount: 0,
            dependencySize: 30_000
        )
    }

    func testInactiveProjectArtifactsSplitRegenerableFromRestorable() throws {
        let old = try makeNodeProject(named: "old-app", lastModified: .now.addingTimeInterval(-200 * 86_400))
        let active = try makeNodeProject(named: "active-app", lastModified: .now)

        let artifacts = QuickCleanSourceItems.projectArtifacts(in: [old, active], olderThan: .oneMonth)

        XCTAssertEqual(artifacts.regenerable.map(\.title), ["old-app/node_modules"])
        XCTAssertEqual(artifacts.restorable.map(\.title), ["old-app/dist"], "dist has no rebuild guarantee")
        XCTAssertTrue(artifacts.regenerable.allSatisfy { $0.bytes > 0 })
        XCTAssertTrue(
            (artifacts.regenerable + artifacts.restorable).allSatisfy { $0.url?.path.contains("active-app") == false },
            "a recently touched project is never offered"
        )
        XCTAssertEqual(
            artifacts.regenerable.first?.detail,
            old.path.appending(path: "node_modules").standardizedFileURL.path,
            "the full path is shown"
        )
    }

    func testProjectRelativeTitleFallsBackToFolderNameOutsideProject() {
        let project = ProjectInfo(
            name: "app",
            path: root,
            technology: .rust,
            lastModifiedDate: .now,
            totalSize: 0,
            childProjectCount: 0,
            dependencySize: 0
        )
        XCTAssertEqual(
            QuickCleanSourceItems.projectRelativeTitle(of: root.appending(path: "a/target"), in: project),
            "app/a/target"
        )
        XCTAssertEqual(
            QuickCleanSourceItems.projectRelativeTitle(of: URL(fileURLWithPath: "/elsewhere/target"), in: project),
            "target"
        )
    }

    // MARK: - Docker

    private func dockerSnapshot(daemon: Bool = true, buildCache: Int64, images: [DockerImage]) -> DockerSnapshot {
        DockerSnapshot(
            isInstalled: true,
            daemonAvailable: daemon,
            version: "27",
            statusMessage: "",
            images: images,
            containers: [],
            volumes: [],
            builderCache: DockerBuilderCache(bytes: buildCache, entryCount: 4, reclaimableBytes: buildCache),
            stats: [],
            diskUsage: nil,
            warnings: []
        )
    }

    private func image(_ id: String, repo: String, tag: String, bytes: Int64, containers: Int?) -> DockerImage {
        DockerImage(
            id: id,
            repository: repo,
            tag: tag,
            bytes: bytes,
            createdSince: "",
            sharedBytes: nil,
            uniqueBytes: bytes,
            containerCount: containers
        )
    }

    func testDockerOffersBuildCacheAndOnlyUnusedDanglingImages() {
        let snapshot = dockerSnapshot(buildCache: 1_000, images: [
            image("sha1", repo: "<none>", tag: "<none>", bytes: 300, containers: 0),
            image("sha2", repo: "<none>", tag: "<none>", bytes: 700, containers: 1),
            image("sha3", repo: "postgres", tag: "16", bytes: 5_000, containers: 0)
        ])

        let items = QuickCleanSourceItems.dockerItems(in: snapshot)

        XCTAssertEqual(items.map(\.target), [.action(.dockerBuildCache), .action(.dockerDanglingImages)])
        XCTAssertEqual(items.map(\.bytes), [1_000, 300], "tagged and in-use images are left alone")
    }

    func testDockerOffersNothingWhenDaemonIsDownOrNothingIsReclaimable() {
        XCTAssertTrue(QuickCleanSourceItems.dockerItems(in: nil).isEmpty)
        XCTAssertTrue(QuickCleanSourceItems.dockerItems(in: dockerSnapshot(
            daemon: false,
            buildCache: 9,
            images: []
        )).isEmpty)
        XCTAssertTrue(QuickCleanSourceItems.dockerItems(in: dockerSnapshot(buildCache: 0, images: [])).isEmpty)
    }

    // MARK: - Simulators

    private func simulator(
        _ id: String,
        unavailable: Bool,
        removable: Bool = true,
        platform: EmulatorPlatform = .simulatorDevices
    ) -> EmulatorImage {
        EmulatorImage(
            id: id,
            platform: platform,
            title: "iPhone \(id)",
            versionLabel: "17.0",
            key: VersionKey.parse("17.0"),
            bytes: 100,
            detail: "",
            removal: .simctlDevice(udid: id),
            isRemovable: removable,
            lastUsed: nil,
            isUnavailable: unavailable
        )
    }

    func testOnlyUnavailableRemovableSimulatorDevicesAreOffered() {
        let items = QuickCleanSourceItems.unavailableSimulatorItems(in: [
            simulator("dead", unavailable: true),
            simulator("healthy", unavailable: false),
            simulator("booted", unavailable: true, removable: false),
            simulator("runtime", unavailable: true, platform: .appleSimulator)
        ])
        XCTAssertEqual(items.map(\.title), ["iPhone dead · 17.0"])
        XCTAssertEqual(items.first?.target.action, .deleteSimulator(simulator("dead", unavailable: true)))
    }

    // MARK: - Android Studio

    func testEmulatorSnapshotsSkipRunningEmulators() throws {
        let avd = root.appending(path: "avd", directoryHint: .isDirectory)
        for name in ["Pixel.avd", "Running.avd"] {
            try FileManager.default.createDirectory(
                at: avd.appending(path: "\(name)/snapshots"),
                withIntermediateDirectories: true
            )
        }
        try Data().write(to: avd.appending(path: "Running.avd/hardware-qemu.ini.lock"))

        let snapshots = AndroidStudioCacheDiscovery.emulatorSnapshotFolders(in: avd)
        XCTAssertEqual(snapshots.map { $0.deletingLastPathComponent().lastPathComponent }, ["Pixel.avd"])
    }

    func testEmulatorSnapshotFolderIsRegenerableOnlyInsideAVDRoot() {
        let snapshot = AndroidStudioCacheDiscovery.avdRoot.appending(path: "Pixel.avd/snapshots")
        XCTAssertTrue(AndroidStudioCacheDiscovery.isEmulatorSnapshotFolder(snapshot))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(snapshot))
        let outside = URL(fileURLWithPath: "/tmp/x.avd/snapshots")
        XCTAssertFalse(AndroidStudioCacheDiscovery.isEmulatorSnapshotFolder(outside))
    }

    // MARK: - Overlap

    private func category(_ id: String, _ paths: [String]) -> QuickCleanCategory {
        QuickCleanCategory(
            id: id,
            name: id,
            summary: "",
            icon: "doc",
            tint: .accentColor,
            domain: .otherCaches,
            safety: .safe,
            items: paths.map { QuickCleanItem(url: URL(fileURLWithPath: $0), bytes: 1) }
        )
    }

    func testOverlapFilterKeepsAncestorsAndFirstDuplicate() {
        let filtered = QuickCleanOverlapFilter.removingNestedItems(from: [
            category("tools", ["/c/.android/cache", "/c/shared", "/c/shared"]),
            category("android", ["/c/.android", "/c/shared"])
        ])
        XCTAssertEqual(filtered[0].items.compactMap(\.url?.path), ["/c/shared"])
        XCTAssertEqual(filtered[1].items.compactMap(\.url?.path), ["/c/.android"])
    }

    func testOverlapFilterNeverDropsActions() {
        var docker = category("docker", [])
        docker = docker.replacingItems([QuickCleanItem(
            target: .action(.dockerBuildCache),
            bytes: 5,
            title: "",
            detail: ""
        )])
        let filtered = QuickCleanOverlapFilter.removingNestedItems(from: [category("a", ["/x"]), docker])
        XCTAssertEqual(filtered[1].items.count, 1)
    }

    // MARK: - Scanner with sources

    func testScannerResolvesDynamicSourcesAndSharesOneProjectWalk() async throws {
        let old = try makeNodeProject(named: "legacy", lastModified: .distantPast)
        let counter = CallCounter()
        let docker = dockerSnapshot(buildCache: 2_000, images: [])
        let deadSimulator = simulator("dead", unavailable: true)
        let sources = QuickCleanSources(
            projects: { await counter.increment(); return [old] },
            inactivityThreshold: { .oneMonth },
            docker: { docker },
            emulators: { [deadSimulator] },
            androidStudioPaths: { [] }
        )
        let scanner = QuickCleanScanner(
            enabledIDs: [
                "project-build-artifacts", "project-environments", "docker-reclaimable", "unavailable-simulators"
            ],
            sources: sources
        )

        let scan = await scanner.scan()

        XCTAssertEqual(
            scan.populatedCategories.map(\.id),
            ["docker-reclaimable", "project-build-artifacts", "project-environments", "unavailable-simulators"]
        )
        let walks = await counter.value
        XCTAssertEqual(walks, 1, "both project categories share one Home-folder walk")
    }

    func testScannerSkipsEmptyFolders() async throws {
        let empty = root.appending(path: "empty", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let option = CleanupOption(
            id: "e",
            name: "E",
            description: "",
            icon: "doc",
            iconColor: "blue",
            domain: .otherCaches,
            safety: .safe,
            paths: [empty.path],
            isSafeByDefault: true,
            category: .system,
            storageKind: .junkFiles
        )
        let scan = await QuickCleanScanner(options: [option], enabledIDs: ["e"]).scan()
        XCTAssertTrue(scan.populatedCategories.isEmpty, "a 0 KB item is noise, not something to clean")
    }
}

private actor CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
