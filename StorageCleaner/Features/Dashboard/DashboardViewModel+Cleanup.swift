import Foundation

/// A cleanup that left items behind, ready to be shown to the user. Presented
/// once, app-wide, from `AppShellView` so every delete path — not just System
/// Junk's inline flow — tells the user what failed and offers a retry.
struct CleanupFailurePrompt: Identifiable {
    /// Routes a retry back through the operation that produced the failure,
    /// so Homebrew kegs retry via `brew uninstall` and not a plain trash.
    enum RetryRoute: Sendable {
        case trash
        case cliRemoval
        case runtimeRemoval

        var feedbackOperation: CleanupFeedback.Operation {
            switch self {
            case .trash: .trash
            case .cliRemoval: .cliPrograms
            case .runtimeRemoval: .runtimeVersions
            }
        }
    }

    let id = UUID()
    let feedback: CleanupFeedback
    let failedURLs: [URL]
    let route: RetryRoute
}

/// Cleanup entry points and post-cleanup reconciliation for
/// ``DashboardViewModel``. Split out so the main file stays under the
/// 620-line SwiftLint limit.
extension DashboardViewModel {
    /// Non-nil when the audit trail could not be written. Shown as a warning
    /// banner on the Cleanup History screen so silent record loss is visible.
    var historyPersistenceWarning: String? {
        historyStore?.lastPersistenceError
    }

    /// Deletes all stored scan history. Invoked from the History screen's
    /// confirmation flow; the `@Query`-driven list empties automatically.
    func clearHistory() {
        historyStore?.clearHistory()
    }

    /// Removes files — regenerable content is deleted immediately, everything else moves to
    /// Trash (see `CleanupMethodResolver`) — and reconciles findings, audit history, and the
    /// volume snapshot. When `surfacingFailure` is `true` (the default), a partial or total
    /// failure raises `cleanupFailure` so `AppShellView` presents the app-wide failure sheet.
    /// Pass `false` only when the caller surfaces failures itself (System Junk, Quick Clean).
    /// Pass `announcingSuccess: false` only when the caller shows its own success summary, and
    /// `skippingTrash: true` only when the user confirmed that nothing goes to the Trash.
    func deleteFiles(
        _ urls: [URL],
        surfacingFailure: Bool = true,
        announcingSuccess: Bool = true,
        skippingTrash: Bool = false,
        progress: CleanupProgressHandler? = nil
    ) async -> CleanupResult {
        guard gateCleanup() else { return .empty }
        let cleanupService = skippingTrash ? cleanupService.skippingTrash : cleanupService
        let access = permissionHandler.beginHomeFolderAccess()
        defer { access?.stop() }
        let precomputedBytes = precomputedCleanupBytes(for: urls)
        let result: CleanupResult
        if let progress {
            result = await cleanupService.delete(
                urls: urls,
                precomputedBytes: precomputedBytes,
                progress: progress
            )
        } else {
            result = await cleanupService.delete(urls: urls, precomputedBytes: precomputedBytes)
        }
        await reconcileCleanup(
            result,
            failureRoute: surfacingFailure ? .trash : nil,
            announcingSuccess: announcingSuccess
        )
        return result
    }

    /// Properly uninstalls CLI programs (Homebrew via `brew uninstall`, others by
    /// trashing) so nothing is left abandoned, then reconciles the `cliApps` finding
    /// and records history. Returns the result so the caller can refresh its view.
    func removeCLIPrograms(_ urls: [URL]) async -> CleanupResult {
        guard gateCleanup() else { return .empty }
        let access = permissionHandler.beginHomeFolderAccess()
        defer { access?.stop() }
        let result = await cliRemovalService.remove(urls)
        await reconcileCleanup(result, auditKind: .cliApps, failureRoute: .cliRemoval)
        return result
    }

    /// Removes older runtime versions (Homebrew kegs via `brew uninstall`, everything else to Trash)
    /// and reconciles the `runtimeVersions` finding. Recorded as a `.runtimeVersions`
    /// audit entry so Cleanup History reflects what was reclaimed. Returns the result
    /// so the caller can refresh its view.
    func removeRuntimeVersions(_ urls: [URL]) async -> CleanupResult {
        guard gateCleanup() else { return .empty }
        let access = permissionHandler.beginHomeFolderAccess()
        defer { access?.stop() }
        let result = await cliRemovalService.remove(urls)
        await reconcileCleanup(result, auditKind: .runtimeVersions, failureRoute: .runtimeRemoval)
        return result
    }

    /// Re-runs a failed cleanup through the operation that produced it.
    func retryCleanup(_ prompt: CleanupFailurePrompt) async {
        switch prompt.route {
        case .trash:
            _ = await deleteFiles(prompt.failedURLs)
        case .cliRemoval:
            _ = await removeCLIPrograms(prompt.failedURLs)
        case .runtimeRemoval:
            _ = await removeRuntimeVersions(prompt.failedURLs)
        }
    }

    func reconcileEmulatorCleanup(
        _ result: EmulatorCleanupResult,
        removedImages images: [EmulatorImage]
    ) async {
        let removedIDs = Set(result.removedIDs)
        let removedImages = images.filter { removedIDs.contains($0.id) }
        guard !removedImages.isEmpty else { return }

        let deletedItems = removedImages.compactMap { image -> DeletedItem? in
            guard let url = image.trashDirectoryURL else { return nil }
            return DeletedItem(originalURL: url, bytesReclaimed: image.bytes)
        }
        lastCleanupResult = CleanupResult(
            deletedURLs: deletedItems.map(\.originalURL),
            deletedItems: deletedItems,
            failedURLs: [],
            totalBytesReclaimed: result.totalBytesReclaimed
        )
        // `simctl` deletes runtimes and devices outright; only Trash-backed images stay allocated.
        let trashed = removedImages.filter { $0.trashDirectoryURL != nil }
        let freed = removedImages.filter { $0.trashDirectoryURL == nil }
        cleanupNotice = CleanupNotice(
            freedBytes: freed.reduce(0) { $0 + $1.bytes },
            freedCount: freed.count,
            trashedBytes: trashed.reduce(0) { $0 + $1.bytes },
            trashedCount: trashed.count
        )

        await refreshVolumeSnapshotAsync()
        recordEmulatorCleanupAudit(removedImages)
        pruneSnapshot(reclaimedBytesByURL: reclaimedBytesByURL(from: deletedItems))
    }

    /// Records Docker-managed removal in the same durable cleanup history as filesystem and
    /// simulator cleanups. Docker resources do not have host filesystem URLs on macOS, so the
    /// audit intentionally has no Finder sample path.
    func reconcileDockerCleanup(_ event: DockerCleanupEvent) async {
        await refreshVolumeSnapshotAsync()
        historyStore?.recordCleanupActions([
            CleanupAuditEntry(
                kind: .dockerArtifacts,
                bytesReclaimed: event.bytesReclaimed,
                itemCount: event.itemCount
            )
        ], disk: currentScanDiskSnapshot())
    }

    private func reconcileCleanup(
        _ result: CleanupResult,
        auditKind: StorageFindingKind? = nil,
        failureRoute: CleanupFailurePrompt.RetryRoute? = nil,
        announcingSuccess: Bool = true
    ) async {
        lastCleanupResult = result
        if announcingSuccess, let notice = CleanupNotice(result: result) {
            cleanupNotice = notice
        }
        // Raise the failure prompt before the empty-deletions guard: an
        // all-failed cleanup is exactly the case the user must hear about.
        if let failureRoute, result.failedCount > 0 {
            cleanupFailure = CleanupFailurePrompt(
                feedback: .failed(result: result, operation: failureRoute.feedbackOperation),
                failedURLs: result.failedURLs.map(\.0),
                route: failureRoute
            )
        }
        guard !result.deletedItems.isEmpty else { return }

        // Refresh the volume snapshot *before* recording the audit, so the
        // "free bytes after" captured on `StoredScan` reflects the volume
        // state once the trashed items are gone. The refresh dispatches a
        // background task; awaiting it here keeps the audit recording in
        // lockstep with the post-cleanup free-bytes value.
        await refreshVolumeSnapshotAsync()

        let reclaimedBytesByURL = reclaimedBytesByURL(from: result.deletedItems)
        if let auditKind {
            historyStore?.recordCleanupActions([
                CleanupAuditEntry(
                    kind: auditKind,
                    bytesReclaimed: result.totalBytesReclaimed,
                    itemCount: result.deletedCount,
                    samplePaths: CleanupAuditRecorder.samplePaths(
                        from: result.deletedItems.map(\.originalURL)
                    )
                )
            ], disk: currentScanDiskSnapshot())
        } else {
            recordCleanupAudit(reclaimedBytesByURL: reclaimedBytesByURL)
        }

        pruneSnapshot(reclaimedBytesByURL: reclaimedBytesByURL)
    }

    private func reclaimedBytesByURL(from deletedItems: [DeletedItem]) -> [URL: Int64] {
        Dictionary(
            deletedItems.map { ($0.originalURL, $0.bytesReclaimed) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Reuses the byte measurements captured by the scan. Directory sizes are expensive to
    /// enumerate, especially for System Junk where one action can contain thousands of cache
    /// folders; measuring them again immediately before moving them to Trash made the cleanup
    /// modal appear stuck and delayed the actual move.
    func precomputedCleanupBytes(for urls: [URL]) -> [URL: Int64] {
        guard let snapshot else { return [:] }
        // Selected URLs come straight from findings, so direct dictionary hits are the norm; this
        // stays O(selected × findings) instead of standardizing every scanned path on the main actor.
        var bytesByURL: [URL: Int64] = [:]
        for url in urls {
            let standardized = url.standardizedFileURL
            for finding in snapshot.findings {
                if let bytes = finding.pathBytes[url] ?? finding.pathBytes[standardized] {
                    bytesByURL[standardized] = bytes
                    break
                }
            }
        }
        return bytesByURL
    }

    func pruneSnapshot(reclaimedBytesByURL: [URL: Int64]) {
        if isScanning {
            removedDuringScan.merge(reclaimedBytesByURL) { current, _ in current }
        }
        guard let currentSnapshot = snapshot, !reclaimedBytesByURL.isEmpty else { return }
        let deletedPaths = Set(reclaimedBytesByURL.keys.map(\.normalizedFilesystemPath))
        let updatedFindings = currentSnapshot.findings.compactMap { finding in
            pruneDeletedPaths(from: finding, reclaimedBytesByURL: reclaimedBytesByURL, deletedPaths: deletedPaths)
        }
        snapshot = ScanSnapshot(
            findings: updatedFindings,
            scannedItemCount: currentSnapshot.scannedItemCount,
            duration: currentSnapshot.duration
        )
    }

    private func recordEmulatorCleanupAudit(_ images: [EmulatorImage]) {
        guard let historyStore else { return }
        let grouped = Dictionary(grouping: images) { image in
            Self.storageKind(for: image)
        }
        let entries = grouped.keys.sorted { $0.rawValue < $1.rawValue }.map { kind in
            let images = grouped[kind, default: []]
            let samplePaths = images.compactMap(\.trashDirectoryURL)
            return CleanupAuditEntry(
                kind: kind,
                bytesReclaimed: images.reduce(0) { $0 + $1.bytes },
                itemCount: images.count,
                samplePaths: CleanupAuditRecorder.samplePaths(from: samplePaths)
            )
        }
        historyStore.recordCleanupActions(entries, disk: currentScanDiskSnapshot())
    }

    static func storageKind(for image: EmulatorImage) -> StorageFindingKind {
        switch image.platform {
        case .appleSimulator, .simulatorDevices:
            .xcodeArtifacts
        case .iosDeviceSupport:
            .iosDeviceSupport
        case .androidEmulator, .androidVirtualDevice:
            .androidStudioArtifacts
        }
    }

    /// Removes the deleted paths from a finding and decrements its byte total using the sizes
    /// captured at delete time, avoiding any synchronous filesystem access on the main actor.
    /// Returns `nil` when the finding has no remaining paths.
    private func pruneDeletedPaths(
        from finding: StorageFinding,
        reclaimedBytesByURL: [URL: Int64],
        deletedPaths: Set<String>
    ) -> StorageFinding? {
        // Duplicate findings are rebuilt from their (pruned) groups so deletions of any copy —
        // including a re-elected keep copy that never appears in `filePaths` — stay consistent.
        if !finding.duplicateGroups.isEmpty {
            return prunedDuplicateFinding(from: finding, deletedURLs: reclaimedBytesByURL)
        }

        // Set-based membership keeps this O(paths) — `matchesFilesystemURL`
        // is normalized-path equality, so a Set of normalized paths is exact.
        let remainingPaths = finding.filePaths.filter { scannedURL in
            !deletedPaths.contains(scannedURL.normalizedFilesystemPath)
        }
        guard !remainingPaths.isEmpty else { return nil }

        let (reclaimedBytes, bytesByPath) = reclaimedBytes(in: finding, reclaimedBytesByURL: reclaimedBytesByURL)
        guard reclaimedBytes > 0 || remainingPaths.count != finding.filePaths.count else { return finding }

        let updatedBytes = max(0, finding.bytes - reclaimedBytes)
        guard updatedBytes > 0 else { return nil }

        let remainingSet = Set(remainingPaths.map(\.normalizedFilesystemPath))
        return StorageFinding(
            kind: finding.kind,
            domain: finding.domain,
            bytes: updatedBytes,
            itemCount: remainingPaths.count,
            safety: finding.safety,
            examples: finding.examples,
            filePaths: remainingPaths,
            pathBytes: Dictionary(
                finding.pathBytes.compactMap { url, _ -> (URL, Int64)? in
                    let path = url.normalizedFilesystemPath
                    guard remainingSet.contains(path), let bytes = bytesByPath[path] else { return nil }
                    return (url, bytes)
                },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    /// Bytes a cleanup removed from `finding`, plus the finding's per-path sizes (keyed by
    /// normalized path) adjusted for anything removed *inside* a tracked folder.
    private func reclaimedBytes(
        in finding: StorageFinding,
        reclaimedBytesByURL: [URL: Int64]
    ) -> (Int64, [String: Int64]) {
        let index = FindingPathIndex(finding)
        var bytesByPath = Dictionary(
            finding.pathBytes.map { ($0.key.normalizedFilesystemPath, $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        var reclaimed: Int64 = 0
        for (url, bytes) in reclaimedBytesByURL {
            guard let trackedPath = index.trackedPath(covering: url) else { continue }
            if trackedPath == url.normalizedFilesystemPath {
                // The whole path leaves the finding, so drop everything the finding counted for
                // it — even when the item had already vanished and the cleanup reclaimed 0.
                reclaimed += max(bytes, bytesByPath[trackedPath] ?? 0)
            } else {
                // Something inside a tracked folder was removed: shrink that folder's size so a
                // later delete of the folder does not count these bytes a second time.
                reclaimed += bytes
                bytesByPath[trackedPath] = max(0, (bytesByPath[trackedPath] ?? 0) - bytes)
            }
        }
        return (reclaimed, bytesByPath)
    }

    /// Records one audit entry per affected category so cleanup history reflects what was
    /// removed. See `DashboardViewModel+CleanupAudit.swift` for the attribution rules
    /// (snapshot-first, `CleanupOption` fallback, `.junkFiles` last resort).
    private func recordCleanupAudit(reclaimedBytesByURL: [URL: Int64]) {
        CleanupAuditRecorder.record(
            reclaimedBytesByURL: reclaimedBytesByURL,
            snapshot: snapshot,
            historyStore: historyStore,
            disk: currentScanDiskSnapshot()
        )
    }
}
