import SwiftUI

/// The "scanning in progress" state. Shows a progress ring and a "category N
/// of M" counter with the space found so far, so the user can see that the
/// scan is making forward progress, not stuck.
struct QuickCleanScanningView: View {
    let progress: QuickCleanViewModel.Progress
    @State private var isQuiet = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            QuickCleanProgressRing(
                fraction: progress.fraction,
                isIndeterminate: progress.isIndeterminate
            )
            VStack(spacing: 6) {
                Text(headline)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if isQuiet {
                ScanQuietNotice()
                    .frame(maxWidth: 480)
            }
            Spacer()
        }
        .padding(28)
        .trackingQuietScan($isQuiet, activity: detail + headline)
    }

    private var headline: String {
        if progress.totalCategories == 0 {
            return "Preparing scan…"
        }
        guard progress.foundBytes > 0 else { return "Scanning your Mac…" }
        return "Found \(StorageFormatting.bytes(progress.foundBytes)) so far"
    }

    private var detail: String {
        if progress.totalCategories == 0 {
            return "Resolving categories"
        }
        return "Category \(progress.completedCategories) of \(progress.totalCategories)"
    }
}
