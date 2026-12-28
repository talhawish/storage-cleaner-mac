import SwiftUI

/// Per-section content for `AppShellView`: each builder pairs a screen's copy with its results
/// view and lets `ScannedSection` decide which state to show.
extension AppShellView {
    func developerStorageView() -> some View {
        let kinds = DeveloperDomains.kinds
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning Developer Storage",
            scanSubtitle: "Only developer storage locations are being scanned.",
            hasFindings: !findings.isEmpty,
            needsEveryKindScanned: true
        ) {
            developerStorageInitialState(action: scan)
        } empty: {
            developerStorageEmptyState(action: scan)
        } results: {
            developerStorageResults(findings: findings, kinds: kinds)
        }
    }

    private func developerStorageResults(
        findings: [StorageFinding],
        kinds: [StorageFindingKind]
    ) -> some View {
        DeveloperStorageView(
            findings: findings,
            onScan: {
                resetDetailNavigation()
                viewModel.startScan(for: kinds)
            },
            onDelete: { urls in
                Task { await viewModel.deleteFiles(urls) }
            },
            onOpenFinding: openFinding,
            onRemoveRuntimeVersions: { urls in await viewModel.removeRuntimeVersions(urls) },
            permissionHandler: viewModel.permissionHandler,
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    func largeFilesView(kinds: [StorageFindingKind]) -> some View {
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning Large Files",
            scanSubtitle: "Only large-file locations are being scanned.",
            hasFindings: !findings.isEmpty
        ) {
            largeFilesInitialState(action: scan)
        } empty: {
            largeFilesEmptyState(action: scan)
        } results: {
            LargeFilesView(
                findings: findings,
                onScan: scan,
                onDelete: { urls in await viewModel.deleteFiles(urls) },
                permissionHandler: viewModel.permissionHandler,
                canUseProActions: viewModel.canCleanup,
                onRequirePro: { _ = viewModel.gateFileAction() }
            )
        }
    }

    func leftoversView(kinds: [StorageFindingKind]) -> some View {
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning Leftovers",
            scanSubtitle: "Only leftover-installer locations are being scanned.",
            hasFindings: !findings.isEmpty
        ) {
            leftoversInitialState(action: scan)
        } empty: {
            leftoversEmptyState(action: scan)
        } results: {
            LeftoversView(
                findings: findings,
                onScan: scan,
                onDelete: { urls in await viewModel.deleteFiles(urls) },
                canUseProActions: viewModel.canCleanup,
                onRequirePro: { _ = viewModel.gateFileAction() }
            )
        }
    }

    func systemJunkView(kinds: [StorageFindingKind]) -> some View {
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning System Junk",
            scanSubtitle: "Comparing user Library entries against installed apps.",
            hasFindings: !findings.isEmpty
        ) {
            systemJunkInitialState(action: scan)
        } empty: {
            systemJunkEmptyState(action: scan)
        } results: {
            systemJunkDestination()
        }
    }

    func mediaCategoryView(title: String, kinds: [StorageFindingKind], emptyStateMessage: String) -> some View {
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning \(title)",
            scanSubtitle: "Only this category is being scanned.",
            hasFindings: !findings.isEmpty
        ) {
            mediaCategoryInitialState(title: title, action: scan)
        } empty: {
            mediaCategoryEmptyState(title: title, message: emptyStateMessage, action: scan)
        } results: {
            mediaCategoryResults(
                title: title,
                findings: findings,
                emptyStateMessage: emptyStateMessage,
                scanAction: scan
            )
        }
    }

    func duplicatesView(kinds: [StorageFindingKind]) -> some View {
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning for Duplicates",
            scanSubtitle: "Comparing media by content to find byte-identical copies.",
            hasFindings: !findings.isEmpty
        ) {
            duplicatesInitialState(action: scan)
        } empty: {
            duplicatesEmptyState(action: scan)
        } results: {
            DuplicatesView(
                findings: findings,
                onScan: scan,
                onDelete: { urls in await viewModel.deleteFiles(urls) },
                permissionHandler: viewModel.permissionHandler,
                canUseProActions: viewModel.canCleanup,
                onRequirePro: { _ = viewModel.gateFileAction() }
            )
        }
    }

    func cliProgramsView(kinds: [StorageFindingKind], emptyStateMessage: String) -> some View {
        let findings = filteredFindings(for: kinds)
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning CLI Programs",
            scanSubtitle: "Only command-line tool locations are being scanned.",
            hasFindings: !findings.isEmpty
        ) {
            cliProgramsInitialState(message: emptyStateMessage, action: scan)
        } empty: {
            cliProgramsEmptyState(message: emptyStateMessage, action: scan)
        } results: {
            CLIProgramsView(
                model: screens.cliPrograms,
                findings: findings,
                emptyStateMessage: emptyStateMessage,
                onScan: scan,
                onRemove: { urls in await viewModel.removeCLIPrograms(urls) },
                canUseProActions: viewModel.canCleanup,
                onRequirePro: { _ = viewModel.gateFileAction() }
            )
        }
    }

    @ViewBuilder
    func findingDestination(for finding: StorageFinding) -> some View {
        if finding.kind == .duplicatePhotos
            || finding.kind == .duplicateVideos
            || finding.kind == .duplicateDocuments {
            duplicateDestination(for: finding)
        } else if finding.kind == .dockerArtifacts {
            dockerDestination()
        } else if finding.kind == .cliApps {
            cliProgramsDestination(for: finding)
        } else if finding.kind == .runtimeVersions {
            runtimeVersionsDestination()
        } else if AppSection.leftovers.filterKinds.contains(finding.kind) {
            leftoversDestination()
        } else if AppSection.systemJunk.filterKinds.contains(finding.kind) {
            systemJunkDestination()
        } else {
            categoryDestination(for: finding)
        }
    }

    private func mediaCategoryResults(
        title: String,
        findings: [StorageFinding],
        emptyStateMessage: String,
        scanAction: @escaping () -> Void
    ) -> some View {
        MediaCategoryView(
            title: title,
            findings: findings,
            emptyStateMessage: emptyStateMessage,
            onScan: scanAction,
            onDelete: { urls in await viewModel.deleteFiles(urls) },
            permissionHandler: viewModel.permissionHandler,
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    /// Re-resolves the finding from the live snapshot: the pushed value is captured at navigation
    /// time and would keep showing copies that were deleted since.
    private func duplicateDestination(for finding: StorageFinding) -> some View {
        DuplicatesView(
            findings: viewModel.snapshot?.findings.filter { $0.kind == finding.kind } ?? [],
            onScan: { viewModel.startScan(for: DuplicateMediaFilter.all.kinds) },
            onDelete: { urls in await viewModel.deleteFiles(urls) },
            permissionHandler: viewModel.permissionHandler,
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    private func dockerDestination() -> some View {
        DockerView(
            service: viewModel.dockerService,
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() },
            onCleanupComplete: viewModel.reconcileDockerCleanup,
            onDockerChanged: { viewModel.startScan(for: [.dockerArtifacts]) }
        )
    }

    private func runtimeVersionsDestination() -> some View {
        RuntimeVersionsView(
            onRemove: { urls in await viewModel.removeRuntimeVersions(urls) },
            permissionHandler: viewModel.permissionHandler,
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    private func leftoversDestination() -> some View {
        LeftoversView(
            findings: filteredFindings(for: AppSection.leftovers.filterKinds),
            onScan: { viewModel.startScan(for: AppSection.leftovers.filterKinds) },
            onDelete: { urls in await viewModel.deleteFiles(urls) },
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    /// System Junk surfaces failures inline via `CleanupFeedback`, so the app-wide failure sheet
    /// stays out of the way.
    private func systemJunkDestination() -> some View {
        SystemJunkView(
            findings: filteredFindings(for: AppSection.systemJunk.filterKinds),
            onScan: { viewModel.startScan(for: AppSection.systemJunk.filterKinds) },
            onDelete: { urls, progressReporter in
                await viewModel.deleteFiles(urls, surfacingFailure: false) { progress in
                    progressReporter.report(progress)
                }
            },
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    private func categoryDestination(for finding: StorageFinding) -> some View {
        CategoryDetailView(
            finding: finding,
            onDelete: { urls in await viewModel.deleteFiles(urls) },
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    @ViewBuilder
    private func cliProgramsDestination(for finding: StorageFinding) -> some View {
        CLIProgramsView(
            model: screens.cliPrograms,
            findings: [finding],
            emptyStateMessage: "Homebrew, version managers, global npm packages, "
                + "and standalone CLI tools you've installed.",
            onScan: { viewModel.startScan(for: [.cliApps]) },
            onRemove: { urls in await viewModel.removeCLIPrograms(urls) },
            canUseProActions: viewModel.canCleanup,
            onRequirePro: { _ = viewModel.gateFileAction() }
        )
    }

    func filteredFindings(for kinds: [StorageFindingKind]) -> [StorageFinding] {
        guard !kinds.isEmpty else { return [] }
        return visibleFindings.filter { kinds.contains($0.kind) }
    }

    var visibleFindings: [StorageFinding] {
        let findings = viewModel.snapshot?.findings ?? []
        guard showReviewItems else {
            return findings.filter { $0.safety == .safe }
        }
        return findings
    }

    func openFinding(_ finding: StorageFinding) {
        route(to: finding)
        viewModel.selectedFinding = finding
    }

    func route(to finding: StorageFinding) {
        detailPath = NavigationPath()
        detailPath.append(finding)
    }

    func resetDetailNavigation() {
        detailPath = NavigationPath()
        viewModel.selectedFinding = nil
    }
}
