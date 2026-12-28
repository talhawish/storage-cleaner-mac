import SwiftUI

/// The "cleaning" state: how many items are done, and what is happening to them.
struct QuickCleanCleaningView: View {
    let itemCount: Int
    let progress: CleanupProgress?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            if let progress, progress.totalCount > 0 {
                ProgressView(value: Double(progress.completedCount), total: Double(progress.totalCount))
                    .frame(maxWidth: 320)
                    .accessibilityLabel("Cleaning")
            } else {
                ProgressView()
                    .controlSize(.large)
            }
            VStack(spacing: 6) {
                Text("Cleaning \(CleanupPlanCopy.items(itemCount))…")
                    .font(.headline)
                Text(progress?.message ?? "Large folders can take a minute.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
        }
        .padding(28)
    }
}
