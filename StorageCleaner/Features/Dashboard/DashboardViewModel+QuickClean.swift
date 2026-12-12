import Foundation

extension DashboardViewModel {
    /// Runs one confirmed Quick Clean: files go through the cleanup service (delete regenerable,
    /// trash the rest), tool actions through Docker and `simctl`. Gated once for the whole run, and
    /// every part lands in the cleanup history. Quick Clean reports the outcome in its own success
    /// view, so the app-wide failure sheet and notice stay suppressed.
    func quickClean(
        _ request: QuickCleanRequest,
        performer: (any QuickCleanActionPerforming)? = nil
    ) async -> QuickCleanOutcome {
        guard !request.isEmpty, gateCleanup() else { return .empty }
        let files = request.urls.isEmpty
            ? CleanupResult.empty
            : await deleteFiles(request.urls, surfacingFailure: false, announcingSuccess: false)
        guard !request.actions.isEmpty else {
            return QuickCleanOutcome(files: files, actions: [])
        }

        let actionPerformer = performer ?? QuickCleanActionPerformer(docker: dockerService, emulators: emulatorService)
        let access = permissionHandler.beginHomeFolderAccess()
        let actions = await actionPerformer.perform(request.actions)
        access?.stop()
        await recordQuickCleanActions(actions)
        return QuickCleanOutcome(files: files, actions: actions)
    }

    private func recordQuickCleanActions(_ outcomes: [QuickCleanActionOutcome]) async {
        let succeeded = outcomes.filter(\.succeeded)
        guard !succeeded.isEmpty else { return }
        await refreshVolumeSnapshotAsync()

        let docker = succeeded.filter { outcome in
            if case .deleteSimulator = outcome.action { return false }
            return true
        }
        let simulators = succeeded.filter { outcome in
            if case .deleteSimulator = outcome.action { return true }
            return false
        }
        let entries = [
            Self.auditEntry(kind: .dockerArtifacts, for: docker),
            Self.auditEntry(kind: .xcodeArtifacts, for: simulators)
        ].compactMap { $0 }
        historyStore?.recordCleanupActions(entries, disk: currentScanDiskSnapshot())
    }

    /// Docker resources and simulator devices have no Finder-visible path, so the entry carries no
    /// sample paths.
    private static func auditEntry(
        kind: StorageFindingKind,
        for outcomes: [QuickCleanActionOutcome]
    ) -> CleanupAuditEntry? {
        guard !outcomes.isEmpty else { return nil }
        return CleanupAuditEntry(
            kind: kind,
            bytesReclaimed: outcomes.reduce(0) { $0 + $1.reclaimedBytes },
            itemCount: outcomes.count
        )
    }
}
