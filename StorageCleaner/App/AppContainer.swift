import Foundation

struct AppContainer: Sendable {
    let storageScanner: any StorageScanning
    let permissionHandler: any StoragePermissionHandling
    let cleanupService: CleanupService
    let diskSpaceReader: any DiskSpaceReading
    let subscriptionService: any SubscriptionService
    let dockerService: DockerService
    let emulatorService: any EmulatorsServicing
    let quickCleanSources: QuickCleanSources

    static var live: AppContainer {
        let permissionHandler = FileSystemPermissionService()
        let dockerService = DockerService.live
        let emulatorService = EmulatorManagementService.live
        return AppContainer(
            storageScanner: SecurityScopedStorageScanner(
                scanner: LiveStorageScanner.live(dockerService: dockerService),
                permissionHandler: permissionHandler
            ),
            permissionHandler: permissionHandler,
            cleanupService: FileManagerCleanupService(),
            diskSpaceReader: LiveDiskSpaceService.shared,
            subscriptionService: StoreKitSubscriptionService(),
            dockerService: dockerService,
            emulatorService: emulatorService,
            quickCleanSources: .live(docker: dockerService, emulators: emulatorService)
        )
    }

    static func current(arguments: [String] = CommandLine.arguments) -> AppContainer {
        if arguments.contains("--use-demo-scanner") {
            return AppContainer(
                storageScanner: DemoStorageScanner(
                    completesImmediately: arguments.contains("--complete-demo-scan-immediately")
                ),
                permissionHandler: DemoPermissionHandler(),
                cleanupService: DemoCleanupService(),
                diskSpaceReader: DemoDiskSpaceService(),
                subscriptionService: DemoSubscriptionService(
                    entitlement: arguments.contains("--use-demo-free-subscription") ? .free : .lifetime
                ),
                dockerService: .demo(),
                emulatorService: DemoEmulatorService(),
                quickCleanSources: .demo
            )
        }

        return .live
    }
}

/// UI-test/demo launches must never enumerate or mutate the developer's real
/// Xcode and Android folders. The simulator screen gets this deterministic,
/// in-memory service through the same composition root as the dashboard scanner.
private final class DemoEmulatorService: @unchecked Sendable, EmulatorsServicing {
    private let lock = NSLock()
    private var images: [EmulatorImage] = [
        EmulatorImage(
            id: "demo-device-support-26-4",
            platform: .iosDeviceSupport,
            title: "iOS 26.4 · iPhone15,3",
            versionLabel: "26.4",
            key: VersionKey.parse("26.4"),
            bytes: 4_750_000_000,
            detail: "Build 22H340",
            removal: .trashDirectory(URL(filePath: "/tmp/StorageCleanerDemo/iOS DeviceSupport/26.4")),
            isRemovable: true,
            lastUsed: nil
        ),
        EmulatorImage(
            id: "demo-device-support-26-5",
            platform: .iosDeviceSupport,
            title: "iOS 26.5 · iPhone15,3",
            versionLabel: "26.5",
            key: VersionKey.parse("26.5"),
            bytes: 5_840_000_000,
            detail: "Build 23E254",
            removal: .trashDirectory(URL(filePath: "/tmp/StorageCleanerDemo/iOS DeviceSupport/26.5")),
            isRemovable: true,
            lastUsed: nil
        )
    ]

    func discover() async -> [EmulatorImage] {
        lock.withLock { images }
    }

    func measuringRemainingSizes(in images: [EmulatorImage]) -> [EmulatorImage] {
        images
    }

    func remove(_ images: [EmulatorImage]) async -> EmulatorCleanupResult {
        let requestedIDs = Set(images.map(\.id))
        lock.withLock { self.images.removeAll { requestedIDs.contains($0.id) } }
        return EmulatorCleanupResult(
            removedIDs: images.map(\.id),
            totalBytesReclaimed: images.reduce(Int64(0)) { $0 + $1.bytes },
            failures: []
        )
    }
}

private struct DemoStorageScanner: StorageScanning {
    let completesImmediately: Bool

    /// Demo inventory spanning several domains and both safety levels so the redesigned Overview
    /// shows a populated breakdown grid, grouped detection rows, and tips.
    static let allFindings: [StorageFinding] = [
        demo(.xcodeArtifacts, .appleDevelopment, bytes: 18_535_280_640, items: 412, safety: .review),
        demo(.iosDeviceSupport, .appleDevelopment, bytes: 20_521_336_832, items: 4, safety: .safe),
        demo(.nodeDependencies, .webDevelopment, bytes: 9_126_805_504, items: 286, safety: .review),
        demo(.dockerArtifacts, .containers, bytes: 6_442_450_944, items: 37, safety: .review),
        demo(.aiModelCaches, .artificialIntelligence, bytes: 4_294_967_296, items: 12, safety: .review),
        demoPath(
            .localAIModels,
            .artificialIntelligence,
            bytes: 7_516_192_768,
            path: "/tmp/StorageCleanerDemo/Models/Example-Model.gguf"
        ),
        demoPath(
            .largeFolders,
            .otherCaches,
            bytes: 2_684_354_560,
            path: "/tmp/StorageCleanerDemo/Unclassified Storage/Local Data"
        ),
        demo(.flutterArtifacts, .mobileDevelopment, bytes: 2_813_624_320, items: 58, safety: .review),
        demo(.reactNativeArtifacts, .mobileDevelopment, bytes: 2_469_396_480, items: 43, safety: .review),
        demo(.androidStudioArtifacts, .mobileDevelopment, bytes: 3_221_225_472, items: 29, safety: .review),
        demo(.pythonDependencies, .otherCaches, bytes: 2_040_109_056, items: 91, safety: .review),
        demo(.rustDependencies, .otherCaches, bytes: 1_288_490_188, items: 76, safety: .safe),
        demo(.goDependencies, .otherCaches, bytes: 947_912_704, items: 44, safety: .safe),
        demo(.phpDependencies, .otherCaches, bytes: 1_395_864_576, items: 52, safety: .review),
        demo(.rubyDependencies, .otherCaches, bytes: 1_019_215_872, items: 35, safety: .review),
        demo(.dotnetDependencies, .otherCaches, bytes: 1_610_612_736, items: 61, safety: .review),
        demo(.gradleDependencies, .otherCaches, bytes: 2_362_556_416, items: 80, safety: .review),
        demo(.cliApps, .cliTooling, bytes: 3_006_906_368, items: 22, safety: .review),
        demo(.runtimeVersions, .cliTooling, bytes: 4_831_838_208, items: 11, safety: .review),
        demo(.largeFiles, .otherCaches, bytes: 5_368_709_120, items: 14, safety: .review),
        demo(.largeVideos, .media, bytes: 3_758_096_384, items: 9, safety: .review),
        demo(.largePhotos, .photos, bytes: 1_127_428_096, items: 27, safety: .review),
        demoDuplicate(.duplicatePhotos, .photos, bytes: 644_245_094, itemName: "duplicate-photo"),
        demoDuplicate(.duplicateVideos, .media, bytes: 1_932_735_283, itemName: "duplicate-video"),
        demoDuplicate(.duplicateDocuments, .documents, bytes: 214_748_365, itemName: "duplicate-document"),
        demo(.browserCaches, .browserData, bytes: 1_503_238_553, items: 64, safety: .safe),
        demo(.screenshots, .screenshots, bytes: 734_003_200, items: 218, safety: .review),
        demo(.screenRecordings, .media, bytes: 2_255_841_280, items: 6, safety: .review),
        demo(.junkFiles, .otherCaches, bytes: 185_597_952, items: 141, safety: .review),
        demo(.installerLeftovers, .documents, bytes: 2_684_354_560, items: 8, safety: .review),
        demo(.androidPackages, .mobileDevelopment, bytes: 912_680_550, items: 16, safety: .review),
        demo(.orphanedAppSupport, .systemJunk, bytes: 2_146_435_072, items: 47, safety: .review),
        demo(.orphanedAppCaches, .systemJunk, bytes: 1_073_741_824, items: 39, safety: .safe),
        demo(.orphanedAppContainers, .systemJunk, bytes: 412_316_860, items: 18, safety: .review),
        demo(.orphanedAppPreferences, .systemJunk, bytes: 8_388_608, items: 124, safety: .review),
        demo(.oldCrashReports, .systemJunk, bytes: 24_117_248, items: 33, safety: .safe),
        demo(.trash, .trash, bytes: 524_288_000, items: 96, safety: .review)
    ]

    private static func demo(
        _ kind: StorageFindingKind,
        _ domain: StorageDomain,
        bytes: Int64,
        items: Int,
        safety: CleanupSafety
    ) -> StorageFinding {
        let examples = Array(kind.summary.split(separator: ", ").prefix(3).map(String.init))
        return StorageFinding(
            kind: kind,
            domain: domain,
            bytes: bytes,
            itemCount: items,
            safety: safety,
            examples: examples,
            filePaths: examples.map { URL(fileURLWithPath: "/tmp/StorageCleanerDemo/\(kind.rawValue)/\($0)") }
        )
    }

    private static func demoDuplicate(
        _ kind: StorageFindingKind,
        _ domain: StorageDomain,
        bytes: Int64,
        itemName: String
    ) -> StorageFinding {
        let root = URL(fileURLWithPath: "/tmp/StorageCleanerDemo/\(kind.rawValue)", isDirectory: true)
        let modifiedAt = Date(timeIntervalSinceNow: -86_400)
        let files = [
            DuplicateFile(
                url: root.appendingPathComponent("\(itemName)-original.dat"),
                bytes: bytes,
                modifiedAt: modifiedAt
            ),
            DuplicateFile(
                url: root.appendingPathComponent("\(itemName)-copy-a.dat"),
                bytes: bytes,
                modifiedAt: modifiedAt
            ),
            DuplicateFile(
                url: root.appendingPathComponent("\(itemName)-copy-b.dat"),
                bytes: bytes,
                modifiedAt: modifiedAt
            )
        ]
        let group = DuplicateGroup(contentHash: "demo-\(kind.rawValue)", files: files, keepURL: files[0].url)
        let removable = group.removableURLs
        return StorageFinding(
            kind: kind,
            domain: domain,
            bytes: group.reclaimableBytes,
            itemCount: removable.count,
            safety: .review,
            examples: removable.map { $0.lastPathComponent },
            filePaths: removable,
            duplicateGroups: [group]
        )
    }

    private static func demoPath(
        _ kind: StorageFindingKind,
        _ domain: StorageDomain,
        bytes: Int64,
        path: String
    ) -> StorageFinding {
        let url = URL(fileURLWithPath: path, isDirectory: kind == .largeFolders)
        return StorageFinding(
            kind: kind,
            domain: domain,
            bytes: bytes,
            itemCount: 1,
            safety: .review,
            examples: [url.lastPathComponent],
            filePaths: [url],
            pathBytes: [url: bytes]
        )
    }

    func scanEvents(for kinds: Set<StorageFindingKind>? = nil) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let progress = ScannerProgress(
                kind: .xcodeArtifacts,
                title: StorageFindingKind.xcodeArtifacts.title,
                state: .scanning,
                inspectedItemCount: 0,
                message: "Scanning demo data"
            )
            continuation.yield(
                .progress(
                    fraction: 0.25,
                    currentLocation: "Scanning demo developer caches",
                    scannedItemCount: 1,
                    scannerProgress: [progress]
                )
            )

            let complete: @Sendable () -> Void = {
                let findings = DemoStorageScanner.allFindings.filter { kinds?.contains($0.kind) ?? true }
                continuation.yield(
                    .completed(
                        ScanSnapshot(
                            findings: findings,
                            scannedItemCount: 1_284,
                            duration: .seconds(4)
                        )
                    )
                )
                continuation.finish()
            }

            if completesImmediately {
                complete()
            } else {
                let task = Task {
                    try? await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled else { return }
                    complete()
                }
                continuation.onTermination = { _ in
                    task.cancel()
                }
            }
        }
    }
}

private struct DemoPermissionHandler: StoragePermissionHandling {
    func currentStatuses() -> [StoragePermissionStatus] {
        [.home].map { scope in
            StoragePermissionStatus(
                scope: scope,
                url: UserHomeDirectory.url,
                state: .accessible
            )
        }
    }

    func beginHomeFolderAccess() -> SecurityScopedResourceAccess? {
        SecurityScopedResourceAccess(url: URL(filePath: "/tmp/demo-stub"), didStartAccessing: false)
    }

    @MainActor
    func requestApplicationsFolderAccess(for applicationsFolder: URL) -> Bool {
        true
    }

    func beginApplicationsFolderAccess(for applicationsFolder: URL) -> SecurityScopedResourceAccess? {
        SecurityScopedResourceAccess(url: applicationsFolder, didStartAccessing: false)
    }
}

private struct DemoCleanupService: CleanupService {
    var methodResolver: CleanupMethodResolver = .live

    private static let bytesByURL: [URL: Int64] = Dictionary(
        uniqueKeysWithValues: DemoStorageScanner.allFindings.flatMap { finding in
            finding.filePaths.map { ($0, demoBytes(for: $0, in: finding)) }
        }
    )

    var skippingTrash: any CleanupService {
        DemoCleanupService(methodResolver: .skippingTrash)
    }

    func delete(urls: [URL]) async -> CleanupResult {
        let items = urls.map { url in
            DeletedItem(
                originalURL: url,
                bytesReclaimed: Self.bytesByURL[url] ?? 0,
                method: methodResolver.method(for: url)
            )
        }
        return CleanupResult(
            deletedURLs: urls,
            deletedItems: items,
            failedURLs: [],
            totalBytesReclaimed: items.reduce(Int64(0)) { $0 + $1.bytesReclaimed }
        )
    }

    private static func demoBytes(for url: URL, in finding: StorageFinding) -> Int64 {
        if let duplicateFile = finding.duplicateGroups
            .flatMap(\.files)
            .first(where: { $0.url == url }) {
            return duplicateFile.bytes
        }
        return finding.itemCount > 0 ? finding.bytes / Int64(finding.itemCount) : finding.bytes
    }
}

/// A subscription service that never contacts StoreKit. Using this in demo /
/// UI-test mode means cleanup is always unlocked and the paywall always shows
/// placeholder products — no StoreKit session configuration needed.
///
/// The service starts with `.lifetime` entitlement so all demo cleanup flows
/// are unblocked out of the box. UI tests can pass `--use-demo-free-subscription`
/// to exercise the free-user gate without contacting StoreKit.
private actor DemoSubscriptionService: SubscriptionService {
    nonisolated let entitlement: SubscriptionEntitlement

    init(entitlement: SubscriptionEntitlement) {
        self.entitlement = entitlement
    }

    func currentEntitlement() async -> SubscriptionEntitlement { entitlement }

    nonisolated func entitlementUpdates() -> AsyncStream<SubscriptionEntitlement> {
        AsyncStream { continuation in
            continuation.yield(entitlement)
            continuation.finish()
        }
    }

    func loadProducts() async throws -> [SubscriptionPlan] { [] }

    func purchase(productID: String) async throws -> PurchaseOutcome {
        .purchased(.lifetime)
    }

    func restore() async throws -> SubscriptionEntitlement { entitlement }

    @MainActor
    func showManageSubscriptions() {}
}
