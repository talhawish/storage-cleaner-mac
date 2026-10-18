import SwiftUI

/// Transient confirmation shown after a cleanup, app-wide, so every delete path tells the user
/// what was freed and what is still waiting in the Trash. Dismisses itself after a few seconds,
/// is announced to VoiceOver, and never animates position when Reduce Motion is on.
struct CleanupNoticeBanner: View {
    let notice: CleanupNotice
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private static let visibleDuration: Duration = .seconds(7)

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.medium) {
            Image(systemName: notice.symbolName)
                .font(AppTheme.Typography.bodyIcon)
                .foregroundStyle(notice.freedCount > 0 ? AppTheme.mint : AppTheme.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.headline)
                    .font(.headline)
                Text(notice.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AppTheme.Spacing.small)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(AppTheme.Spacing.mediumLarge)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .strokeBorder(AppTheme.hairline)
        }
        .shadow(color: .black.opacity(0.15), radius: 18, y: 6)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cleanup-notice")
        .task(id: notice.id) {
            AccessibilityNotification.Announcement("\(notice.headline). \(notice.detail)").post()
            try? await Task.sleep(for: Self.visibleDuration)
            guard !Task.isCancelled else { return }
            onDismiss()
        }
    }
}
