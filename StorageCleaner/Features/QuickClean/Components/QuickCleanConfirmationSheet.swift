import SwiftUI

/// Confirms a Quick Clean run before anything is removed. Shows exactly what will happen: how many
/// file bytes are freed now versus moved to the Trash (`CleanupPlan`), which Docker / simulator
/// actions run, and how much each selected category contributes.
struct QuickCleanConfirmationSheet: View {
    let categories: [QuickCleanCategory]
    let selection: Set<QuickCleanTarget>
    var methodResolver: CleanupMethodResolver = .live
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @State private var confirmed = false
    /// Resolved off the main actor: recognizing project build folders checks for manifests on disk.
    @State private var plan: CleanupPlan?

    private var selectedCategories: [(category: QuickCleanCategory, items: [QuickCleanItem])] {
        categories.compactMap { category in
            let items = category.selectedItems(in: selection)
            return items.isEmpty ? nil : (category, items)
        }
    }

    private var selectedItems: [QuickCleanItem] {
        selectedCategories.flatMap(\.items)
    }

    private var fileItems: [QuickCleanItem] { selectedItems.filter { $0.url != nil } }
    private var actionItems: [QuickCleanItem] { selectedItems.filter { $0.target.action != nil } }
    private var totalBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }
    private var fileBytes: Int64 { fileItems.reduce(0) { $0 + $1.bytes } }

    private var fileCopy: CleanupPlanCopy {
        CleanupPlanCopy(plan: plan, itemCount: fileItems.count)
    }

    private var isAwaitingPlan: Bool {
        !fileItems.isEmpty && plan == nil
    }

    private var title: String {
        actionItems.isEmpty ? fileCopy.title : "Clean up \(CleanupPlanCopy.items(selectedItems.count))"
    }

    private var subtitle: String {
        guard !actionItems.isEmpty else { return fileCopy.subtitle }
        return fileItems.isEmpty
            ? "Docker and Xcode reclaim this space with their own tools; it can't be restored from the Trash."
            : "Files follow the plan below. Docker and simulator space is reclaimed by their own tools."
    }

    var body: some View {
        ConfirmationModal(
            variant: .destructive,
            title: title,
            subtitle: subtitle,
            trailing: .sizeBadge(value: StorageFormatting.bytes(totalBytes), tint: AppTheme.rose),
            showsCloseButton: false,
            confirm: AppModalActionBar.Action(
                title: actionItems.isEmpty ? fileCopy.confirmTitle : "Clean Up",
                systemImage: actionItems.isEmpty ? fileCopy.confirmSymbolName : "sparkles",
                isProminent: true,
                isDestructive: true,
                isDisabled: confirmed || isAwaitingPlan,
                isDefault: true,
                action: {
                    confirmed = true
                    onConfirm()
                }
            ),
            cancel: AppModalActionBar.CancelAction(title: "Cancel", action: onCancel),
            isProcessing: confirmed
        ) {
            if let plan, !fileItems.isEmpty {
                CleanupPlanBreakdown(plan: plan, totalBytes: fileBytes, hasPerItemBytes: true)
            }
            if !actionItems.isEmpty {
                AppModalSection(
                    title: "Reclaimed by developer tools",
                    subtitle: "Nothing in use is removed",
                    systemImage: "terminal.fill",
                    tint: AppTheme.cyan
                ) {
                    rows(actionItems) { actionRow($0) }
                }
            }
            AppModalSection(
                title: "Selected categories",
                subtitle: "Review individual items in the list before confirming",
                systemImage: "square.stack.3d.up.fill",
                tint: AppTheme.rose
            ) {
                rows(selectedCategories.map(\.category)) { category in
                    categoryRow(category, items: category.selectedItems(in: selection))
                }
            }
        }
        .task { await resolvePlan() }
    }

    private func rows<Element: Identifiable, Row: View>(
        _ elements: [Element],
        @ViewBuilder row: @escaping (Element) -> Row
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(elements.enumerated()), id: \.element.id) { index, element in
                row(element)
                if index < elements.count - 1 {
                    Divider().padding(.leading, 44)
                }
            }
        }
        .padding(.vertical, 4)
        .cardSurface()
    }

    private func categoryRow(_ category: QuickCleanCategory, items: [QuickCleanItem]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: category.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(category.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(CleanupPlanCopy.items(items.count))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(StorageFormatting.bytes(items.reduce(0) { $0 + $1.bytes }))
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func actionRow(_ item: QuickCleanItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppTheme.cyan)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(item.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(StorageFormatting.bytes(item.bytes))
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func resolvePlan() async {
        let files = fileItems
        guard !files.isEmpty else { return }
        let urls = files.compactMap(\.url)
        let bytes = Dictionary(
            files.compactMap { item in item.url.map { ($0, item.bytes) } },
            uniquingKeysWith: { first, _ in first }
        )
        let resolver = methodResolver
        plan = await Task.detached(priority: .userInitiated) {
            resolver.plan(for: urls, bytesByURL: bytes)
        }.value
    }
}
