import SwiftUI

/// Explains a scan that has gone without news for a while. macOS pauses the app's file access until
/// the user answers a permission prompt and doesn't tell the app, so this names the likely cause
/// without claiming it. Pair it with `trackingQuietScan(_:activity:)`.
struct ScanQuietNotice: View {
    var body: some View {
        Label(
            "This step is taking a while. If macOS is asking whether Storage Cleaner may access a folder or "
                + "data from other apps, answer it so the scan can continue.",
            systemImage: "hand.raised.fill"
        )
        .font(.callout)
        .foregroundStyle(AppTheme.orange)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("scan-quiet-notice")
    }
}

extension View {
    /// Sets `isQuiet` once `activity`, any text that changes as the scan advances, has stayed the
    /// same for ten seconds, and clears it as soon as the scan moves again.
    func trackingQuietScan(_ isQuiet: Binding<Bool>, activity: String) -> some View {
        task(id: activity) {
            isQuiet.wrappedValue = false
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            isQuiet.wrappedValue = true
        }
    }
}
