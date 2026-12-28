import SwiftUI

/// Shows the running scan at the bottom of the sidebar on every screen. Clicking it opens Overview,
/// where the scan's details and its cancel button are.
struct SidebarScanStatus: View {
    let progress: Double
    var isCompact = false
    let open: () -> Void

    private var percent: String { progress.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        Button(action: open) {
            Group {
                if isCompact {
                    ProgressView(value: progress)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .frame(width: AppTheme.MiniSidebar.buttonSize, height: AppTheme.MiniSidebar.buttonSize)
                        .tooltip("Scanning, \(percent)")
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Scanning…")
                            Spacer()
                            Text(percent)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption.weight(.medium))
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the running scan")
        .accessibilityLabel("Scan in progress, \(percent)")
        .accessibilityHint("Shows the running scan")
        .accessibilityIdentifier("sidebar-scan-status")
    }
}
