import Foundation

struct NodeDependencyScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .nodeDependencies
    let title = StorageFindingKind.nodeDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .nodeDependencies,
            domain: .webDevelopment,
            paths: DependencyPaths.Node.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct PythonDependencyScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .pythonDependencies
    let title = StorageFindingKind.pythonDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .pythonDependencies,
            domain: .otherCaches,
            paths: DependencyPaths.Python.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct RustDependencyScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .rustDependencies
    let title = StorageFindingKind.rustDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .rustDependencies,
            domain: .otherCaches,
            paths: DependencyPaths.Rust.cacheDirs,
            safety: .safe,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct GoDependencyScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .goDependencies
    let title = StorageFindingKind.goDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .goDependencies,
            domain: .otherCaches,
            paths: DependencyPaths.Golang.cacheDirs,
            safety: .safe,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct RubyDependencyScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .rubyDependencies
    let title = StorageFindingKind.rubyDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .rubyDependencies,
            domain: .otherCaches,
            paths: DependencyPaths.Ruby.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct DotNetCacheScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .dotnetDependencies
    let title = StorageFindingKind.dotnetDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .dotnetDependencies,
            domain: .otherCaches,
            paths: DependencyPaths.DotNet.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct GradleCacheScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .gradleDependencies
    let title = StorageFindingKind.gradleDependencies.title
    private let scanner: PathListScanner

    init(collector: FileSystemCollector) {
        scanner = PathListScanner(
            kind: .gradleDependencies,
            domain: .mobileDevelopment,
            paths: DependencyPaths.Gradle.cacheDirs,
            safety: .review,
            collector: collector
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct LargeVideoScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .largeVideos
    let title = StorageFindingKind.largeVideos.title
    private let scanner: FilePatternScanner

    init(
        roots: [URL] = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Movies"),
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop")
        ]),
        minimumBytes: Int64 = LargeFileThreshold.collectionFloor.bytes,
        collector: any FileTraversing
    ) {
        // Same floor and largest-first retention as Large Files, which
        // displays these results: without them the 2,000-file cap kept
        // whichever small clips were enumerated first.
        scanner = FilePatternScanner(
            kind: .largeVideos,
            domain: .media,
            roots: roots,
            safety: .review,
            collector: collector,
            prioritizeLargest: true
        ) { record in
            record.bytes >= minimumBytes
                && DependencyPaths.Media.videoExtensions.contains(record.pathExtensionLowercased)
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct ScreenRecordingScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .screenRecordings
    let title = StorageFindingKind.screenRecordings.title
    private let scanner: FilePatternScanner

    init(
        roots: [URL] = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Movies"),
            DependencyPaths.home("Desktop"),
            DependencyPaths.home("Downloads")
        ]),
        collector: any FileTraversing
    ) {
        scanner = FilePatternScanner(
            kind: .screenRecordings,
            domain: .media,
            roots: roots,
            safety: .review,
            collector: collector
        ) { record in
            guard DependencyPaths.Media.videoExtensions.contains(record.pathExtensionLowercased) else {
                return false
            }
            let name = record.nameLowercased
            return name.contains("screen recording") || name.contains("recording")
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct LargePhotoScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .largePhotos
    let title = StorageFindingKind.largePhotos.title
    private let scanner: FilePatternScanner

    init(
        roots: [URL] = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Pictures"),
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop")
        ]),
        minimumBytes: Int64 = LargeFileThreshold.collectionFloor.bytes,
        collector: any FileTraversing
    ) {
        // See `LargeVideoScanner`: same floor and retention as Large Files.
        scanner = FilePatternScanner(
            kind: .largePhotos,
            domain: .photos,
            roots: roots,
            safety: .review,
            collector: collector,
            prioritizeLargest: true
        ) { record in
            record.bytes >= minimumBytes
                && DependencyPaths.Media.allImageExtensions.contains(record.pathExtensionLowercased)
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct DuplicatePhotoScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .duplicatePhotos
    let title = StorageFindingKind.duplicatePhotos.title
    private let scanner: DuplicateMediaScanner

    init(collector: any FileTraversing, snapshotCache: DirectorySnapshotCache? = nil) {
        let mediaRoots = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Pictures"),
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop")
        ])
        scanner = DuplicateMediaScanner(
            kind: .duplicatePhotos,
            domain: .photos,
            roots: mediaRoots,
            extensions: DependencyPaths.Media.allImageExtensions,
            minimumBytes: 250_000,
            collector: collector,
            snapshotCache: snapshotCache
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct DuplicateVideoScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .duplicateVideos
    let title = StorageFindingKind.duplicateVideos.title
    private let scanner: DuplicateMediaScanner

    init(collector: any FileTraversing, snapshotCache: DirectorySnapshotCache? = nil) {
        let mediaRoots = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Movies"),
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop")
        ])
        scanner = DuplicateMediaScanner(
            kind: .duplicateVideos,
            domain: .media,
            roots: mediaRoots,
            extensions: DependencyPaths.Media.videoExtensions,
            minimumBytes: 5_000_000,
            collector: collector,
            snapshotCache: snapshotCache
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct DuplicateDocumentScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .duplicateDocuments
    let title = StorageFindingKind.duplicateDocuments.title
    private let scanner: DuplicateMediaScanner

    init(collector: any FileTraversing, snapshotCache: DirectorySnapshotCache? = nil) {
        let documentRoots = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Documents"),
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop")
        ])
        scanner = DuplicateMediaScanner(
            kind: .duplicateDocuments,
            domain: .documents,
            roots: documentRoots,
            extensions: DependencyPaths.Documents.documentExtensions,
            minimumBytes: 50_000,
            collector: collector,
            snapshotCache: snapshotCache
        )
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}

struct JunkFileScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .junkFiles
    let title = StorageFindingKind.junkFiles.title
    private let scanner: FilePatternScanner

    init(collector: any FileTraversing) {
        let junkRoots = ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Desktop"),
            DependencyPaths.home("Library/Logs")
        ])
        scanner = FilePatternScanner(
            kind: .junkFiles,
            domain: .otherCaches,
            roots: junkRoots,
            safety: .review,
            collector: collector
        ) { record in
            let junkExtensions = ["tmp", "temp", "log", "crash"]
            return junkExtensions.contains(record.pathExtensionLowercased)
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }
}
