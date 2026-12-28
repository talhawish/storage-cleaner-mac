import Foundation
import Observation
import SwiftUI

/// Drives the Quick Clean modal: runs the scan, exposes the per-category results, and coordinates
/// user selections through to the final cleanup.
///
/// Extracted from `QuickCleanView` so the view stays declarative and the stateful logic
/// (selection bookkeeping, expansion, phase transitions, progress) is independently testable.
@MainActor
@Observable
final class QuickCleanViewModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case review
        case cleaning
        case success
        /// Sandbox-only: the user hasn't granted home folder access, so the scanner can't measure
        /// sizes. The view shows a permission prompt instead of an empty list.
        case needsAccess
    }

    typealias Progress = QuickCleanScanner.Progress

    /// With more populated categories than this the review list starts collapsed, so every
    /// category header (and its total) fits on screen before any item list.
    static let expandAllCategoryLimit = 3

    private(set) var phase: Phase = .idle
    private(set) var progress = Progress()
    private(set) var scan: QuickCleanScan = QuickCleanScan(categories: [])
    private(set) var selection: Set<QuickCleanTarget> = []
    private(set) var expandedCategoryIDs: Set<String> = []
    /// How far the running cleanup is; `nil` until the first item is handled.
    private(set) var cleanupProgress: CleanupProgress?
    private(set) var lastOutcome: QuickCleanOutcome?
    /// Human-readable summary of why items could not be cleaned. `nil` when the last cleanup had
    /// no failures.
    private(set) var failureMessage: String?
    /// Free-bytes snapshot captured when the scan starts. Drives the "free before / after" pill.
    private(set) var freeBytesAtStart: Int64?
    /// Free-bytes snapshot captured after the cleanup returns.
    private(set) var freeBytesAtEnd: Int64?

    private let scanner: QuickCleanScanner
    typealias CleanHandler = @MainActor (
        QuickCleanRequest,
        @escaping CleanupProgressHandler
    ) async -> QuickCleanOutcome

    private let onClean: CleanHandler
    private let volumeProvider: @MainActor () async -> Int64?
    private var scanTask: Task<Void, Never>?

    init(
        scanner: QuickCleanScanner = QuickCleanScanner(),
        onClean: @escaping CleanHandler,
        volumeProvider: @escaping @MainActor () async -> Int64? = { nil }
    ) {
        self.scanner = scanner
        self.onClean = onClean
        self.volumeProvider = volumeProvider
    }

    // MARK: - Derived state

    var totalSelectedBytes: Int64 {
        scan.selectedBytes(in: selection)
    }

    var totalSelectedItems: Int {
        selection.count
    }

    var populatedCategories: [QuickCleanCategory] {
        scan.populatedCategories
    }

    /// What the user's Settings include in Quick Clean, biggest first.
    var enabledCategories: [QuickCleanCategory] {
        populatedCategories.filter(\.isEnabled).sorted { $0.bytes > $1.bytes }
    }

    /// Everything else the scan found, biggest first. Listed so big wins aren't hidden behind
    /// Settings, but never selected for the user.
    var otherCategories: [QuickCleanCategory] {
        populatedCategories.filter { !$0.isEnabled }.sorted { $0.bytes > $1.bytes }
    }

    var hasSelection: Bool { !selection.isEmpty }

    /// The selection split into what the cleanup service removes and what tools run.
    func selectedRequest(skippingTrash: Bool = false) -> QuickCleanRequest {
        let items = scan.selectedItems(in: selection)
        return QuickCleanRequest(
            urls: items.compactMap(\.url).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending },
            actions: items.compactMap { item in
                item.target.action.map { QuickCleanActionRequest(action: $0, estimatedBytes: item.bytes) }
            },
            skipsTrash: skippingTrash
        )
    }

    // MARK: - Phase transitions

    func startScan() {
        cancelScan()
        phase = .scanning
        progress = Progress()
        scan = QuickCleanScan(categories: [])
        selection = []
        expandedCategoryIDs = []
        lastOutcome = nil
        failureMessage = nil
        freeBytesAtStart = nil
        freeBytesAtEnd = nil
        Task { @MainActor [weak self] in
            self?.freeBytesAtStart = await self?.volumeProvider()
        }

        scanTask = Task { [weak self] in
            guard let scanner = self?.scanner else { return }
            let result = await scanner.scan { progress in
                await MainActor.run { self?.progress = progress }
            }
            guard !Task.isCancelled else { return }
            self?.handleScanComplete(result)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
    }

    /// `skippingTrash` is the confirmation's choice to delete everything for good.
    func performCleanup(skippingTrash: Bool = false) {
        let request = selectedRequest(skippingTrash: skippingTrash)
        guard !request.isEmpty else { return }
        phase = .cleaning
        failureMessage = nil
        cleanupProgress = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await onClean(request, progressHandler())
            lastOutcome = outcome
            freeBytesAtEnd = await volumeProvider()
            failureMessage = Self.failureSummary(for: outcome)
            phase = .success
        }
    }

    /// Progress arrives from the cleanup service's own threads.
    private func progressHandler() -> CleanupProgressHandler {
        { [weak self] progress in
            Task { @MainActor in self?.cleanupProgress = progress }
        }
    }

    // MARK: - Selection

    func isSelected(_ target: QuickCleanTarget) -> Bool {
        selection.contains(target)
    }

    func toggle(_ target: QuickCleanTarget) {
        if selection.contains(target) {
            selection.remove(target)
        } else {
            selection.insert(target)
        }
    }

    /// Selects everything found except what a running program is using.
    func selectAll() {
        selection = scan.categories.reduce(into: []) { $0.formUnion($1.bulkSelectableTargets) }
    }

    /// Back to what the scan selected: safe items of the options that are on in Settings.
    func selectRecommended() {
        selection = scan.categories.reduce(into: []) { $0.formUnion($1.preselectedTargets) }
    }

    func deselectAll() {
        selection.removeAll()
    }

    func toggleCategory(_ category: QuickCleanCategory) {
        if isCategoryFullySelected(category) {
            selection.subtract(category.items.map(\.target))
        } else {
            selection.formUnion(category.bulkSelectableTargets)
        }
    }

    /// `true` when everything the category's checkbox can select is selected.
    func isCategoryFullySelected(_ category: QuickCleanCategory) -> Bool {
        !category.isEmpty && category.bulkSelectableTargets.isSubset(of: selection)
    }

    func isCategoryPartiallySelected(_ category: QuickCleanCategory) -> Bool {
        !isCategoryFullySelected(category) && category.items.contains { selection.contains($0.target) }
    }

    // MARK: - Expansion

    func isExpanded(_ category: QuickCleanCategory) -> Bool {
        expandedCategoryIDs.contains(category.id)
    }

    func toggleExpansion(_ category: QuickCleanCategory) {
        if expandedCategoryIDs.contains(category.id) {
            expandedCategoryIDs.remove(category.id)
        } else {
            expandedCategoryIDs.insert(category.id)
        }
    }

    // MARK: - Internals

    /// `nil` when everything succeeded. Partial failures matter as much as total ones: "cleaned
    /// some, couldn't clean N" must never be reported as a clean success.
    static func failureSummary(for outcome: QuickCleanOutcome) -> String? {
        let failed = outcome.failedCount
        guard failed > 0 else {
            return outcome.cleanedCount == 0
                ? "No items were cleaned. You may need to upgrade to Pro to perform cleanup actions."
                : nil
        }
        let reason = outcome.failureMessages.first ?? "Check file permissions and try again."
        return "\(CleanupPlanCopy.items(failed)) could not be cleaned. \(reason)"
    }

    private func handleScanComplete(_ result: QuickCleanScan) {
        scan = result
        progress = Progress(
            completedCategories: result.categories.count,
            totalCategories: result.categories.count,
            foundBytes: result.totalBytes
        )
        if result.accessDenied {
            selection = []
            phase = .needsAccess
            return
        }
        let populated = result.populatedCategories
        guard !populated.isEmpty else {
            lastOutcome = .empty
            phase = .success
            return
        }
        // Review-first items and items in use wait for an explicit choice.
        selectRecommended()
        expandedCategoryIDs = populated.count <= Self.expandAllCategoryLimit ? Set(populated.map(\.id)) : []
        phase = .review
    }
}

extension QuickCleanViewModel {
    /// Test seam: feeds a pre-computed scan result into the view model and drives the same
    /// transitions a real scan would.
    func setScanResultForTesting(_ result: QuickCleanScan) {
        cancelScan()
        handleScanComplete(result)
    }
}
