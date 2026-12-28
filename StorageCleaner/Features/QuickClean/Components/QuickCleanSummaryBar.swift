import SwiftUI

/// Summary header shown at the top of the Quick Clean review phase: how much is
/// selected, out of everything the scan found.
struct QuickCleanSummaryBar: View {
    let selectedItemCount: Int
    let selectedBytes: Int64
    let foundBytes: Int64
    let onSelectRecommended: () -> Void
    let onSelectAll: () -> Void
    let onDeselectAll: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text("\(StorageFormatting.bytes(foundBytes)) found on this Mac")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 2) {
                Text(StorageFormatting.bytes(selectedBytes))
                    .font(AppTheme.Typography.summaryValue.monospacedDigit())
                    .foregroundStyle(AppTheme.accent)
                    .contentTransition(.numericText())
                Text("to clean")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 110, alignment: .trailing)

            BulkSelectionMenu(
                onSelectRecommended: onSelectRecommended,
                onSelectAll: onSelectAll,
                onDeselectAll: onDeselectAll
            )
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var title: String {
        selectedItemCount == 0 ? "Nothing selected" : "\(CleanupPlanCopy.items(selectedItemCount)) selected"
    }
}

/// Small menu for changing the whole selection at once.
private struct BulkSelectionMenu: View {
    let onSelectRecommended: () -> Void
    let onSelectAll: () -> Void
    let onDeselectAll: () -> Void

    var body: some View {
        Menu {
            Button("Safe items only", systemImage: "checkmark.shield", action: onSelectRecommended)
            Button("Everything not in use", systemImage: "checkmark.circle.fill", action: onSelectAll)
            Button("Nothing", systemImage: "circle", action: onDeselectAll)
        } label: {
            HStack(spacing: 4) {
                Text("Select")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppTheme.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                AppTheme.accent.opacity(0.12),
                in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
