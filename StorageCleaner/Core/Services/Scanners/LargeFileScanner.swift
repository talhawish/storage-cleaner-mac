import Foundation

struct LargeFileScanner: StorageCategoryScanning {
    let kind: StorageFindingKind = .largeFiles
    let title = StorageFindingKind.largeFiles.title
    private let scanner: FilePatternScanner
    private let safetyPolicy: LargeFileSafetyPolicy

    /// User folders searched by the Large Files section. Large videos and photos are walked over
    /// the same folders so every large file belongs to exactly one of the three kinds.
    static var userFolderRoots: [URL] {
        ScanPreferences.includingExternalVolumes([
            DependencyPaths.home("Desktop"),
            DependencyPaths.home("Downloads"),
            DependencyPaths.home("Documents"),
            DependencyPaths.home("Movies"),
            DependencyPaths.home("Pictures")
        ])
    }

    /// Videos and images are reported by `LargeVideoScanner` / `LargePhotoScanner`. Claiming them
    /// here too listed every large video twice and double-counted it in reclaimable totals.
    static func isMediaClaimedElsewhere(_ record: FileRecord) -> Bool {
        let fileExtension = record.pathExtensionLowercased
        return DependencyPaths.Media.videoExtensions.contains(fileExtension)
            || DependencyPaths.Media.allImageExtensions.contains(fileExtension)
    }

    init(
        roots: [URL] = LargeFileScanner.userFolderRoots,
        minimumBytes: Int64 = LargeFileThreshold.collectionFloor.bytes,
        safetyPolicy: LargeFileSafetyPolicy = LargeFileSafetyPolicy(),
        modelDiscoveryPolicy: HomeStorageDiscoveryPolicy = .live,
        collector: any FileTraversing
    ) {
        self.safetyPolicy = safetyPolicy
        scanner = FilePatternScanner(
            kind: .largeFiles,
            domain: .otherCaches,
            roots: roots,
            safety: .review,
            collector: collector,
            prioritizeLargest: true
        ) { record in
            // The size gate reads the traversal's prefetched bytes — cheap —
            // so the safety policy (which may stat for executability) only
            // runs for files already past the floor.
            record.bytes >= minimumBytes
                && !Self.isMediaClaimedElsewhere(record)
                && !Self.isLocalAIModel(record, policy: modelDiscoveryPolicy)
                && safetyPolicy.isReviewSafeCandidate(record.url)
        }
    }

    func scan() async -> CategoryScanResult {
        await scanner.scan()
    }

    private static func isLocalAIModel(_ record: FileRecord, policy: HomeStorageDiscoveryPolicy) -> Bool {
        guard policy.includesModelLocation(record.url),
              let format = LocalAIModelFormat(url: record.url) else { return false }
        return format.isLikelyModel(
            at: record.url,
            bytes: record.bytes,
            defaultMinimum: policy.minimumModelBytes
        )
    }
}

struct LargeFileSafetyPolicy: Sendable {
    private let blockedPathComponents = GeneratedDirectoryNames.userFileWalkPruned.union([
        "Applications", "Library", "System", "build"
    ])

    func isReviewSafeCandidate(_ url: URL) -> Bool {
        let components = PathSafetyComponents.relevantComponents(for: url)
        guard components.isDisjoint(with: blockedPathComponents) else { return false }
        guard !url.lastPathComponent.hasPrefix(".") else { return false }
        if DependencyPaths.Leftovers.largeFilePackageExtensions.contains(url.pathExtension.lowercased()) {
            return true
        }
        guard !isExecutable(url) else { return false }
        return true
    }

    private func isExecutable(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isExecutableKey])
        return values?.isExecutable == true
    }
}
