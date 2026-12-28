import SwiftUI

/// One file, directory, or tool action in the Quick Clean review list. The row owns its checkbox
/// and the parent owns the actual selection state. Files show their full path; actions show what
/// the tool will do with the space.
struct QuickCleanFileRow: View {
    let item: QuickCleanItem
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { isSelected },
                set: { _ in onToggle() }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .accessibilityLabel(item.title)

            // The tap target excludes the checkbox so a click on it never toggles twice.
            details
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { onToggle() }
    }

    private var accessibilityLabel: String {
        [item.title, StorageFormatting.bytes(item.bytes), item.inUseBy.map { "In use by \($0)" }, item.detail]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private var details: some View {
        HStack(spacing: 10) {
            icon
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.detail)
            }

            Spacer(minLength: 8)

            if let program = item.inUseBy {
                Text("In use by \(program)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.orange)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(AppTheme.orange.opacity(0.12), in: Capsule())
                    .help("Quit \(program) before you remove this")
            }

            Text(StorageFormatting.bytes(item.bytes))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var icon: some View {
        ZStack {
            if let url = item.url {
                RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                    .fill(FileRowIconStyle.background(for: url))
                Image(systemName: FileRowIconStyle.symbol(for: url))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FileRowIconStyle.foreground(for: url))
                    .accessibilityHidden(true)
            } else {
                RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                    .fill(AppTheme.cyan.opacity(0.14))
                Image(systemName: item.target.action?.device?.platform.symbolName ?? "terminal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.cyan)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 24, height: 24)
    }
}
