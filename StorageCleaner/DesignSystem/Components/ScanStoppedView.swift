import SwiftUI

/// Shown after the user cancels a scan that had found nothing yet, so an unfinished scan never
/// reads as "nothing here".
struct ScanStoppedView: View {
    let action: () -> Void

    var body: some View {
        EmptyStateView(
            title: "Scan stopped",
            message: "The scan was cancelled before it finished, so there is nothing to show yet.",
            systemImage: "pause.circle",
            tint: AppTheme.accent,
            actionTitle: "Scan Again",
            action: action
        )
        .accessibilityIdentifier("scan-stopped")
    }
}
