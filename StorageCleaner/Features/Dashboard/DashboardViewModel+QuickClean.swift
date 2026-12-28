import Foundation

extension DashboardViewModel {
    /// Runs one confirmed Quick Clean: files go through the cleanup service (delete regenerable,
    /// trash the rest), tool actions through Docker, `simctl`, and the emulator service. Gated once
    /// for the whole run, and every part lands in the cleanup history. Quick Clean reports the
    /// outcome in its own success view, so the app-wide failure sheet and notice stay suppressed.
    func quickClean(
        _ request: QuickCleanRequest,
        performer: (any QuickCleanActionPerforming)? = nil,
        progress: CleanupProgressHandler? = nil
    ) async -> QuickCleanOutcome {
        guard !request.isEmpty, gateCleanup() else { return .empty }
        let files = request.urls.isEmpty
            ? CleanupResult.empty
            : await deleteFiles(
                request.urls,
                surfacingFailure: false,
                announcingSuccess: false,
                skippingTrash: request.skipsTrash,
                progress: progress
            )
        guard !request.actions.isEmpty else {
            return QuickCleanOutcome(files: files, actions: [])
        }

        let actionPerformer = performer ?? QuickCleanActionPerformer(docker: dockerService, emulators: emulatorService)
        let access = permissionHandler.beginHomeFolderAccess()
        let actions = await actionPerformer.perform(request.actions, skippingTrash: request.skipsTrash)
        access?.stop()
        await recordQuickCleanActions(actions)
        return QuickCleanOutcome(files: files, actions: actions)
    }

    /// Docker resources and simulators have no Finder-visible path, so only Android devices carry
    /// sample paths.
    private func recordQuickCleanActions(_ outcomes: [QuickCleanActionOutcome]) async {
        let succeeded = outcomes.filter(\.succeeded)
        guard !succeeded.isEmpty else { return }
        await refreshVolumeSnapshotAsync()

        let grouped = Dictionary(grouping: succeeded) { outcome in
            outcome.action.device.map(Self.storageKind(for:)) ?? .dockerArtifacts
        }
        let entries = grouped.sorted { $0.key.rawValue < $1.key.rawValue }.map { kind, outcomes in
            CleanupAuditEntry(
                kind: kind,
                bytesReclaimed: outcomes.reduce(0) { $0 + $1.reclaimedBytes },
                itemCount: outcomes.count,
                samplePaths: CleanupAuditRecorder.samplePaths(
                    from: outcomes.compactMap(\.action.device?.trashDirectoryURL)
                )
            )
        }
        historyStore?.recordCleanupActions(entries, disk: currentScanDiskSnapshot())
    }
}
