import SwiftUI

/// The Quick Clean modal. Owns the phase machine and the per-category
/// expansion state; everything else lives in the subcomponents under
/// `Components/` so this file stays under the type-body-length limit.
struct QuickCleanView: View {
    var onOpenSettings: (() -> Void)?

    @Environment(\.dismiss)
    private var dismiss
    @State private var viewModel: QuickCleanViewModel
    @State private var showCleanConfirmation = false

    /// Pre-built view model. The dashboard uses this entry point so the
    /// scanner can be wired with a `StoragePermissionHandling` and acquire
    /// security-scoped access to the home folder before measuring sizes.
    init(
        viewModel: QuickCleanViewModel,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.onOpenSettings = onOpenSettings
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            content
        }
        .frame(width: 680, height: 560)
        .background(AppTheme.appBackground)
        .sheet(isPresented: $showCleanConfirmation) {
            confirmationSheet
        }
        .onDisappear { viewModel.cancelScan() }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.phase {
        case .idle:
            readyView
        case .scanning:
            scanningView
        case .review:
            reviewView
        case .cleaning:
            cleaningView
        case .success:
            successView
        case .needsAccess:
            needsAccessView
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        QuickCleanHeader(
            subtitle: headerSubtitle,
            showsSettingsButton: onOpenSettings != nil
                && (viewModel.phase == .idle || viewModel.phase == .review),
            onSettings: { onOpenSettings?() },
            onClose: { dismiss() }
        )
    }

    private var headerSubtitle: String {
        switch viewModel.phase {
        case .idle:
            return "Caches, build output, Docker, and simulators in one step"
        case .scanning:
            return "Scanning enabled categories…"
        case .review:
            return "Review the items you'd like to clean"
        case .cleaning:
            return "Cleaning selected items…"
        case .success:
            if let outcome = viewModel.lastOutcome,
               outcome.cleanedCount == 0,
               outcome.failedCount == 0 {
                return "No items were found to clean"
            }
            return "Cleanup finished"
        case .needsAccess:
            return "Home Folder access is required"
        }
    }

    // MARK: - Phases

    private var readyView: some View {
        QuickCleanReadyView(
            onStartScan: { viewModel.startScan() }
        )
    }

    private var scanningView: some View {
        QuickCleanScanningView(
            progress: viewModel.progress
        )
    }

    private var reviewView: some View {
        VStack(spacing: 0) {
            QuickCleanSummaryBar(
                selectedItemCount: viewModel.totalSelectedItems,
                selectedBytes: viewModel.totalSelectedBytes,
                totalCategories: viewModel.populatedCategories.count,
                onSelectAll: viewModel.selectAll,
                onDeselectAll: viewModel.deselectAll
            )
            Divider()
            reviewList
            Divider()
            reviewFooter
        }
    }

    private var reviewList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(viewModel.populatedCategories) { category in
                    QuickCleanCategoryCard(
                        category: category,
                        isExpanded: viewModel.isExpanded(category),
                        isFullySelected: viewModel.isCategoryFullySelected(category),
                        isPartiallySelected: viewModel.isCategoryPartiallySelected(category),
                        tint: category.tint,
                        onToggleCategory: { viewModel.toggleCategory(category) },
                        onToggleExpansion: { viewModel.toggleExpansion(category) },
                        onToggleItem: { viewModel.toggle($0.target) },
                        isItemSelected: { viewModel.isSelected($0.target) }
                    )
                }
            }
            .padding(20)
        }
    }

    private var reviewFooter: some View {
        HStack(spacing: 12) {
            Button("Cancel") { dismiss() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)

            Spacer()

            Button {
                showCleanConfirmation = true
            } label: {
                Label("Review & Confirm", systemImage: "checkmark.shield.fill")
                    .frame(minWidth: 200)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!viewModel.hasSelection)
            .keyboardShortcut(.defaultAction)
        }
        .padding(20)
    }

    private var cleaningView: some View {
        QuickCleanCleaningView(itemCount: viewModel.totalSelectedItems)
    }

    private var needsAccessView: some View {
        QuickCleanNeedsAccessView(onClose: { dismiss() })
    }

    private var successView: some View {
        QuickCleanSuccessView(
            outcome: viewModel.lastOutcome,
            cleanedCategories: cleanedCategories(),
            freeBytesBefore: viewModel.freeBytesAtStart,
            freeBytesAfter: viewModel.freeBytesAtEnd,
            failureMessage: viewModel.failureMessage,
            onScanAgain: { viewModel.startScan() },
            onClose: { dismiss() }
        )
    }

    private func cleanedCategories() -> [QuickCleanCleanedCategory] {
        guard let outcome = viewModel.lastOutcome else { return [] }
        return viewModel.scan.cleanedCategories(in: outcome)
    }

    // MARK: - Confirmation

    private var confirmationSheet: some View {
        QuickCleanConfirmationSheet(
            categories: viewModel.populatedCategories,
            selection: viewModel.selection,
            onConfirm: {
                showCleanConfirmation = false
                viewModel.performCleanup()
            },
            onCancel: { showCleanConfirmation = false }
        )
    }
}
