import SwiftUI

/// Confirms a Quick Clean run before anything is removed. Shows exactly what will happen: how many
/// file bytes are freed now versus moved to the Trash (`CleanupPlan`), which Docker / simulator
/// actions run, and how much each selected category contributes. When something would go to the
/// Trash, the user can choose to delete it for good instead and get the space right away.
struct QuickCleanConfirmationSheet: View {
    let categories: [QuickCleanCategory]
    let selection: Set<QuickCleanTarget>
    var methodResolver: CleanupMethodResolver = .live
    /// `false` in the sandbox, where commands running in a terminal can't be detected.
    var seesRunningCommands = !AppSandbox.isActive
    /// Receives `true` when the user chose to skip the Trash.
    let onConfirm: (Bool) -> Void
    let onCancel: () -> Void

    /// Tall enough to show the plan and the Trash choice without scrolling.
    private static let height: CGFloat = 600

    @State private var confirmed = false
    @State private var skipsTrash = false
    /// Bytes that go to the Trash unless the user skips it. Kept from the first plan, so the option
    /// stays visible after it is switched on.
    @State private var trashableFileBytes: Int64 = 0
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

    private var devices: [EmulatorImage] { actionItems.compactMap(\.target.action?.device) }
    private var programsInUse: [String] { Set(selectedItems.compactMap(\.inUseBy)).sorted() }

    private var trashableBytes: Int64 {
        actionItems.reduce(trashableFileBytes) { $1.target.action?.movesToTrash == true ? $0 + $1.bytes : $0 }
    }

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
        if skipsTrash { return "Everything selected is deleted for good. This can't be undone." }
        return actionItems.isEmpty ? fileCopy.subtitle : "Check what happens to each item below."
    }

    var body: some View {
        ConfirmationModal(
            variant: .destructive,
            title: title,
            subtitle: subtitle,
            trailing: .sizeBadge(value: StorageFormatting.bytes(totalBytes), tint: AppTheme.rose),
            showsCloseButton: false,
            preferredHeight: Self.height,
            confirm: AppModalActionBar.Action(
                title: actionItems.isEmpty ? fileCopy.confirmTitle : "Clean Up",
                systemImage: actionItems.isEmpty ? fileCopy.confirmSymbolName : "sparkles",
                isProminent: true,
                isDestructive: true,
                isDisabled: confirmed || isAwaitingPlan,
                isDefault: true,
                action: {
                    confirmed = true
                    onConfirm(skipsTrash)
                }
            ),
            cancel: AppModalActionBar.CancelAction(title: "Cancel", action: onCancel),
            isProcessing: confirmed
        ) {
            if !programsInUse.isEmpty {
                AppModalBanner(
                    systemImage: "exclamationmark.triangle.fill",
                    tint: AppTheme.orange,
                    text: "Some selected items are in use. Quit \(programsInUse.formatted()) first, or go back "
                        + "and deselect them."
                )
            }
            if !seesRunningCommands, !fileItems.isEmpty {
                AppModalBanner(
                    systemImage: "terminal",
                    tint: AppTheme.cyan,
                    text: "Storage Cleaner can't see commands running in Terminal. Let any builds or installs "
                        + "finish first."
                )
            }
            if !devices.isEmpty {
                AppModalBanner(
                    systemImage: "apps.iphone",
                    tint: AppTheme.orange,
                    text: "Simulators and emulators are removed with the apps and data on them. You can create "
                        + "the devices again, but they start empty."
                )
            }
            if let plan, !fileItems.isEmpty {
                CleanupPlanBreakdown(plan: plan, totalBytes: fileBytes, hasPerItemBytes: true)
            }
            if trashableBytes > 0 {
                skipTrashToggle
            }
            if !actionItems.isEmpty {
                AppModalSection(
                    title: "Docker and devices",
                    subtitle: "Nothing that is running is removed",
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
        .task(id: skipsTrash) { await resolvePlan() }
    }

    private var skipTrashToggle: some View {
        Toggle(isOn: $skipsTrash) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Skip the Trash")
                    .font(.callout.weight(.semibold))
                Text("Frees \(StorageFormatting.bytes(trashableBytes)) now instead of after you empty the Trash.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityIdentifier("quick-clean-skip-trash")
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
            Image(systemName: item.target.action?.device?.platform.symbolName ?? "terminal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppTheme.cyan)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(skipsTrash && item.target.action?.movesToTrash == true ? "Deleted for good" : item.detail)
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
        let resolver = skipsTrash ? CleanupMethodResolver.skippingTrash : methodResolver
        let resolved = await Task.detached(priority: .userInitiated) {
            resolver.plan(for: urls, bytesByURL: bytes)
        }.value
        guard !Task.isCancelled else { return }
        plan = resolved
        if !skipsTrash { trashableFileBytes = resolved.bytes(using: .moveToTrash) }
    }
}
