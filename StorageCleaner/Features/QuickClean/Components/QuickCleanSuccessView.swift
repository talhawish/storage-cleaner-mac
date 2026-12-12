import SwiftUI

/// The terminal state of Quick Clean: either "Clean Complete!", "Nothing to
/// clean", or "Cleanup failed". Includes an optional per-category breakdown
/// of what was actually removed, and an optional "free before / after" pill
/// when the caller captured disk-space snapshots.
struct QuickCleanSuccessView: View {
    let outcome: QuickCleanOutcome?
    let cleanedCategories: [QuickCleanCleanedCategory]
    let freeBytesBefore: Int64?
    let freeBytesAfter: Int64?
    let failureMessage: String?
    let onScanAgain: () -> Void
    let onClose: () -> Void

    init(
        outcome: QuickCleanOutcome?,
        cleanedCategories: [QuickCleanCleanedCategory],
        freeBytesBefore: Int64? = nil,
        freeBytesAfter: Int64? = nil,
        failureMessage: String? = nil,
        onScanAgain: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.outcome = outcome
        self.cleanedCategories = cleanedCategories
        self.freeBytesBefore = freeBytesBefore
        self.freeBytesAfter = freeBytesAfter
        self.failureMessage = failureMessage
        self.onScanAgain = onScanAgain
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            HeroBadge(
                systemImage: iconName,
                tint: tint,
                symbolSize: 44
            )
            VStack(spacing: 8) {
                Text(title)
                    .font(.title2.weight(.semibold))
                if let outcome {
                    Text(QuickCleanSummaryFormatter.summary(for: outcome))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let failureMessage {
                    Text(failureMessage)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.orange)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                }
            }

            if let outcome, outcome.cleanedCount > 0, !cleanedCategories.isEmpty {
                cleanupBreakdown(categories: cleanedCategories)
                    .padding(.top, 4)
            }

            if showsDiskImpact {
                FreeSpaceImpactPill(
                    freeBytesBefore: freeBytesBefore ?? 0,
                    freeBytesAfter: freeBytesAfter ?? 0
                )
                .padding(.top, 4)
            }

            HStack(spacing: 12) {
                Button("Close") { onClose() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)

                Button {
                    onScanAgain()
                } label: {
                    Label("Scan Again", systemImage: "arrow.clockwise")
                        .frame(minWidth: 140)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)

            Spacer()
        }
        .padding(28)
    }

    private var showsDiskImpact: Bool {
        guard let before = freeBytesBefore, let after = freeBytesAfter else { return false }
        return before > 0 && after > 0
    }

    private var iconName: String {
        if let outcome, outcome.failedCount > 0, outcome.cleanedCount == 0 {
            return "exclamationmark.triangle.fill"
        }
        return "checkmark.seal.fill"
    }

    private var tint: Color {
        if let outcome, outcome.failedCount > 0, outcome.cleanedCount == 0 {
            return AppTheme.orange
        }
        return AppTheme.mint
    }

    private var title: String {
        guard let outcome else { return "Clean Complete!" }
        if outcome.cleanedCount == 0 && outcome.failedCount == 0 {
            return "Nothing to clean"
        }
        if outcome.cleanedCount == 0 {
            return "Cleanup failed"
        }
        return "Clean Complete!"
    }

    private static let breakdownMaxHeight: CGFloat = 150
    private static let unscrolledCategoryLimit = 5

    private func cleanupBreakdown(categories: [QuickCleanCleanedCategory]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Categories cleaned")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            // Quick Clean can sweep two dozen categories; scroll instead of pushing the actions
            // out of the fixed-height modal.
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(categories) { category in
                        HStack(spacing: 8) {
                            Image(systemName: category.icon)
                                .foregroundStyle(category.tint)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(category.name)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Text(StorageFormatting.bytes(category.reclaimedBytes))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxHeight: Self.breakdownMaxHeight)
            .fixedSize(horizontal: false, vertical: categories.count <= Self.unscrolledCategoryLimit)
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(
                AppTheme.subtleSurface,
                in: RoundedRectangle(cornerRadius: AppTheme.Radius.medium, style: .continuous)
            )
        }
        .frame(maxWidth: 420)
    }
}

/// Pill rendered inside the Quick Clean success view when the caller passed
/// free-bytes snapshots. Shows the volume's free space before the cleanup
/// and the freshly-captured free space after. Trash moves can leave free
/// space unchanged until the user empties the Trash, so the pill calls that
/// out explicitly instead of implying the bytes are immediately available.
private struct FreeSpaceImpactPill: View {
    let freeBytesBefore: Int64
    let freeBytesAfter: Int64

    private var delta: Int64 {
        freeBytesAfter - freeBytesBefore
    }

    private var tint: Color { delta > 0 ? AppTheme.mint : .secondary }
    private var impactText: String {
        if delta > 0 {
            return "+\(StorageFormatting.bytes(delta)) available now"
        }
        if delta == 0 {
            return "Free space unchanged — empty the Trash to reclaim trashed items"
        }
        return "Free space changed during cleanup"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "internaldrive")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Free before")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.4)
                    Text(StorageFormatting.bytes(freeBytesBefore))
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Image(systemName: "arrow.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Free after")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.4)
                    Text(StorageFormatting.bytes(freeBytesAfter))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint)
                }

                Text(impactText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.Radius.chip, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.chip, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        }
        .frame(maxWidth: 420)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Free space \(StorageFormatting.bytes(freeBytesBefore)) before, "
                + "\(StorageFormatting.bytes(freeBytesAfter)) after"
                + ", \(impactText)"
        )
    }
}
