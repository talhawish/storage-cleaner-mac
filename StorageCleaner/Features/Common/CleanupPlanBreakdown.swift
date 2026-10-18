import SwiftUI

/// Shows, before confirmation, how much space a cleanup frees immediately versus how much only
/// moves to the Trash (and therefore stays allocated until the Trash is emptied).
struct CleanupPlanBreakdown: View {
    let plan: CleanupPlan
    /// The selection's total, used for a single-method plan when per-item sizes are unknown.
    let totalBytes: Int64
    /// `false` when per-item sizes are unknown, so a mixed plan shows counts only.
    let hasPerItemBytes: Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(visibleMethods.enumerated()), id: \.element) { index, method in
                row(for: method)
                if index < visibleMethods.count - 1 {
                    Divider().padding(.leading, 44)
                }
            }
        }
        .padding(.vertical, AppTheme.Spacing.extraSmall)
        .cardSurface()
    }

    private var visibleMethods: [CleanupMethod] {
        CleanupMethod.allCases.filter { plan.itemCount(using: $0) > 0 }
    }

    private func row(for method: CleanupMethod) -> some View {
        let count = plan.itemCount(using: method)
        let bytes = plan.uniformMethod == nil ? plan.bytes(using: method) : totalBytes
        let showsBytes = hasPerItemBytes || plan.uniformMethod != nil
        return HStack(spacing: 10) {
            Image(systemName: method.symbolName)
                .font(AppTheme.Typography.rowLabel)
                .foregroundStyle(Self.tint(for: method))
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(method.title)
                    .font(.callout.weight(.semibold))
                Text(Self.explanation(for: method))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AppTheme.Spacing.small)
            VStack(alignment: .trailing, spacing: 2) {
                if showsBytes {
                    Text(StorageFormatting.bytes(bytes))
                        .font(.callout.weight(.semibold).monospacedDigit())
                }
                Text(CleanupPlanCopy.items(count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cleanup-plan-\(method.rawValue)")
    }

    static func tint(for method: CleanupMethod) -> Color {
        switch method {
        case .deletePermanently: AppTheme.mint
        case .moveToTrash: AppTheme.orange
        }
    }

    private static func explanation(for method: CleanupMethod) -> String {
        switch method {
        case .deletePermanently:
            "Space is freed now. Caches and build output are rebuilt by your tools when needed."
        case .moveToTrash:
            "Restorable from the Trash. Space is freed once you empty the Trash."
        }
    }
}

/// Per-row marker showing whether an item is deleted immediately or moved to Trash.
struct CleanupMethodBadge: View {
    let method: CleanupMethod?

    var body: some View {
        if let method {
            Image(systemName: method.symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(CleanupPlanBreakdown.tint(for: method))
                .help(method.title)
                .accessibilityLabel(method.title)
        }
    }
}
