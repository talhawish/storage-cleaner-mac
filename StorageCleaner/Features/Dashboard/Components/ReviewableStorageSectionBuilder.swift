import SwiftUI

/// Shared builder for categories whose findings must be reviewed by the user.
extension AppShellView {
    func reviewableStorageView(
        title: String,
        kinds: [StorageFindingKind],
        subtitle: String,
        emptyMessage: String
    ) -> some View {
        let findings = filteredFindings(for: kinds)
        let hasHiddenFindings = findings.isEmpty
            && (viewModel.snapshot?.findings ?? []).contains { kinds.contains($0.kind) }
        let scan = { viewModel.startScan(for: kinds) }
        return ScannedSection(
            viewModel: viewModel,
            kinds: kinds,
            scanTitle: "Scanning \(title)",
            scanSubtitle: subtitle,
            hasFindings: !findings.isEmpty,
            needsEveryKindScanned: true
        ) {
            reviewableStorageInitialState(
                title: "Find \(title)",
                subtitle: subtitle + " Unfamiliar data is always review-only.",
                actionTitle: "Scan \(title)",
                systemImage: kinds.contains(.localAIModels) ? "sparkles" : "folder.badge.questionmark",
                action: scan
            )
        } empty: {
            if hasHiddenFindings {
                reviewableStorageHiddenItemsState(action: { showReviewItems = true })
            } else {
                reviewableStorageEmptyState(
                    title: "No matching items in \(title)",
                    message: emptyMessage + " Only accessible locations are included.",
                    action: scan
                )
            }
        } results: {
            StorageFindingsView(
                title: title,
                findings: findings,
                onScan: scan,
                onOpenFinding: openFinding
            )
        }
    }
}
