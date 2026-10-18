import Foundation

struct XcodeStorageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .xcodeArtifacts
    let title = StorageFindingKind.xcodeArtifacts.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .xcodeArtifacts,
            domain: .appleDevelopment,
            paths: [
                DependencyPaths.Apple.derivedData,
                DependencyPaths.Apple.archives,
                DependencyPaths.Apple.swiftPM
            ] + DependencyPaths.Apple.regenerableCaches,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct DockerStorageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .dockerArtifacts
    let title = StorageFindingKind.dockerArtifacts.title
    private let dockerService: DockerService
    private let fallbackScanner: PathListScanner

    init(collector: FileSystemCollector, dockerService: DockerService) {
        self.dockerService = dockerService
        fallbackScanner = PathListScanner(
            kind: .dockerArtifacts,
            domain: .containers,
            paths: DependencyPaths.Docker.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        let snapshot = await dockerService.loadSnapshot()
        if snapshot.daemonAvailable {
            guard let diskUsage = snapshot.diskUsage else {
                return CategoryScanResult(
                    finding: nil,
                    inspectedItemCount: snapshot.itemCount,
                    message: "Docker reclaimable storage is temporarily unavailable"
                )
            }
            let reclaimableBytes = diskUsage.reclaimableBytes
            guard reclaimableBytes > 0 else {
                return CategoryScanResult(
                    finding: nil,
                    inspectedItemCount: snapshot.itemCount,
                    message: "Docker has no currently reclaimable storage"
                )
            }
            return CategoryScanResult(
                finding: StorageFinding(
                    kind: .dockerArtifacts,
                    domain: .containers,
                    bytes: reclaimableBytes,
                    itemCount: max(snapshot.itemCount, 1),
                    safety: .review,
                    examples: snapshot.overviewExamples,
                    filePaths: []
                ),
                inspectedItemCount: snapshot.itemCount,
                message: "Measured reclaimable Docker images, containers, volumes, and builder cache"
            )
        }

        return await fallbackScanner.scan()
    }
}

struct FlutterStorageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .flutterArtifacts
    let title = StorageFindingKind.flutterArtifacts.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .flutterArtifacts,
            domain: .mobileDevelopment,
            paths: DependencyPaths.Flutter.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct AndroidStudioStorageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .androidStudioArtifacts
    let title = StorageFindingKind.androidStudioArtifacts.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .androidStudioArtifacts,
            domain: .mobileDevelopment,
            paths: DependencyPaths.Android.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct AndroidPackageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .androidPackages
    let title = StorageFindingKind.androidPackages.title
    private let scanner: FilePatternScanner

    init(
        roots: [URL] = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop"),
            DependencyPaths.home("Documents"),
            DependencyPaths.home("Developer")
        ]),
        collector: any FileTraversing
    ) {
        scanner = FilePatternScanner(
            kind: .androidPackages,
            domain: .mobileDevelopment,
            roots: roots,
            safety: .review,
            collector: collector
        ) { record in
            DependencyPaths.Leftovers.androidPackageExtensions.contains(record.pathExtensionLowercased)
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct ScreenshotStorageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .screenshots
    let title = StorageFindingKind.screenshots.title
    private let scanner: FilePatternScanner

    init(
        roots: [URL] = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Desktop"),
            DependencyPaths.home("Pictures"),
            DependencyPaths.home("Downloads")
        ]),
        collector: any FileTraversing
    ) {
        scanner = FilePatternScanner(
            kind: .screenshots,
            domain: .screenshots,
            roots: roots,
            safety: .review,
            collector: collector
        ) { record in
            guard DependencyPaths.Media.allImageExtensions.contains(record.pathExtensionLowercased) else {
                return false
            }
            let name = record.nameLowercased
            return name.contains("screenshot") || name.contains("screen shot") || name.contains("simulator screen shot")
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct BrowserCacheScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .browserCaches
    let title = StorageFindingKind.browserCaches.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .browserCaches,
            domain: .browserData,
            paths: DependencyPaths.Browser.cacheDirs,
            safety: .safe,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

/// Caches of test runners, build tools, IDEs, and editors (`DeveloperToolCaches`). All are
/// regenerable, so the finding is safe and its items are deleted immediately on cleanup.
struct DeveloperToolCacheScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .developerToolCaches
    let title = StorageFindingKind.developerToolCaches.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .developerToolCaches,
            domain: .otherCaches,
            paths: DeveloperToolCaches.paths,
            safety: .safe,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct TrashStorageScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .trash
    let title = StorageFindingKind.trash.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .trash,
            domain: .trash,
            paths: [DependencyPaths.home(".Trash")],
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}
