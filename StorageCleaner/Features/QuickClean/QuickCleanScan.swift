import SwiftUI

/// A cleanup Quick Clean runs through a tool instead of removing a file: the space belongs to
/// Docker's VM or CoreSimulator, so only their own commands can reclaim it safely.
enum QuickCleanAction: Hashable, Sendable {
    /// `docker builder prune --force`.
    case dockerBuildCache
    /// `docker image prune --force`: untagged images no container uses.
    case dockerDanglingImages
    /// `xcrun simctl delete <udid>` for a device whose runtime is gone.
    case deleteSimulator(EmulatorImage)

    /// What happens to the space, shown in the review list and the confirmation.
    var effectDescription: String {
        switch self {
        case .dockerBuildCache: "Pruned by Docker · rebuilt on the next build"
        case .dockerDanglingImages: "Pruned by Docker · only untagged, unused layers"
        case .deleteSimulator: "Deleted with simctl · re-creatable from Xcode"
        }
    }
}

/// What one Quick Clean item removes. A file is deleted or trashed by the cleanup service; an
/// action is run by `QuickCleanActionPerforming`.
enum QuickCleanTarget: Hashable, Sendable {
    case file(URL)
    case action(QuickCleanAction)

    var fileURL: URL? {
        guard case let .file(url) = self else { return nil }
        return url
    }

    var action: QuickCleanAction? {
        guard case let .action(action) = self else { return nil }
        return action
    }
}

/// One file, directory, or tool action that Quick Clean discovered. The `id` is the target, so
/// the same path can never appear twice in a single scan result.
struct QuickCleanItem: Identifiable, Hashable, Sendable {
    let target: QuickCleanTarget
    let bytes: Int64
    /// Headline in the review list: the folder name, or a project-relative path for project
    /// artifacts (`my-app/android/app/build`).
    let title: String
    /// Secondary line: the full path for files, the effect for actions.
    let detail: String

    init(target: QuickCleanTarget, bytes: Int64, title: String, detail: String) {
        self.target = target
        self.bytes = bytes
        self.title = title
        self.detail = detail
    }

    /// A file or directory, titled by its name and described by its full path.
    init(url: URL, bytes: Int64, title: String? = nil) {
        self.init(
            target: .file(url),
            bytes: bytes,
            title: title ?? url.lastPathComponent,
            detail: url.standardizedFileURL.path
        )
    }

    var id: QuickCleanTarget { target }
    var url: URL? { target.fileURL }
}

/// One enabled `CleanupOption` and everything Quick Clean found for it. The `id` is the option's
/// stable identifier (e.g. `"xcode-derived"`), so each category is unique even when many options
/// belong to the same `StorageDomain`.
struct QuickCleanCategory: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let summary: String
    let icon: String
    let tint: Color
    let domain: StorageDomain
    let safety: CleanupSafety
    let items: [QuickCleanItem]

    var bytes: Int64 {
        items.reduce(Int64(0)) { $0 + $1.bytes }
    }

    var itemCount: Int { items.count }

    var isEmpty: Bool { items.isEmpty }

    func replacingItems(_ items: [QuickCleanItem]) -> QuickCleanCategory {
        QuickCleanCategory(
            id: id,
            name: name,
            summary: summary,
            icon: icon,
            tint: tint,
            domain: domain,
            safety: safety,
            items: items
        )
    }
}

/// The full set of categories produced by one Quick Clean scan. Provides the computed totals that
/// the header and review footer render.
struct QuickCleanScan: Hashable, Sendable {
    let categories: [QuickCleanCategory]
    /// `true` when the scan ran on a sandboxed build but the user hadn't granted home folder
    /// access. The view surfaces this as an "Access required" state instead of an empty (and
    /// misleadingly clean) review list.
    let accessDenied: Bool

    init(categories: [QuickCleanCategory], accessDenied: Bool = false) {
        self.categories = categories
        self.accessDenied = accessDenied
    }

    var allItems: [QuickCleanItem] {
        categories.flatMap(\.items)
    }

    var totalBytes: Int64 {
        categories.reduce(Int64(0)) { $0 + $1.bytes }
    }

    var totalItemCount: Int {
        categories.reduce(0) { $0 + $1.itemCount }
    }

    var isEmpty: Bool { categories.allSatisfy(\.isEmpty) }

    /// Categories that actually have something to clean, in display order. Categories with zero
    /// items are kept out of the review list but stay in the scan so the "scanned N categories"
    /// copy stays accurate.
    var populatedCategories: [QuickCleanCategory] {
        categories.filter { !$0.isEmpty }
    }
}

extension QuickCleanScan {
    /// The items the user has selected across every category, in scan order.
    func selectedItems(in selection: Set<QuickCleanTarget>) -> [QuickCleanItem] {
        allItems.filter { selection.contains($0.target) }
    }

    func selectedBytes(in selection: Set<QuickCleanTarget>) -> Int64 {
        selectedItems(in: selection).reduce(Int64(0)) { $0 + $1.bytes }
    }
}

extension QuickCleanCategory {
    /// The category's items the user has selected, used by the confirmation sheet so it only
    /// lists what is about to be removed.
    func selectedItems(in selection: Set<QuickCleanTarget>) -> [QuickCleanItem] {
        items.filter { selection.contains($0.target) }
    }
}

/// One category from a completed Quick Clean run, carrying the bytes and items that were
/// *actually* cleaned. Distinct from `QuickCleanCategory` (the *scanned* state) so the success view
/// shows the real reclaimed total even when an item failed or its size drifted after the scan.
struct QuickCleanCleanedCategory: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let icon: String
    let tint: Color
    let domain: StorageDomain
    let safety: CleanupSafety
    let reclaimedBytes: Int64
    /// Items that were cleaned, in scan order. Excludes items that failed.
    let reclaimedItems: [QuickCleanItem]

    var itemCount: Int { reclaimedItems.count }
    var isEmpty: Bool { reclaimedItems.isEmpty }
}

extension QuickCleanScan {
    /// Builds the per-category success breakdown from what really happened. A category is
    /// included only if at least one of its items was cleaned.
    func cleanedCategories(in outcome: QuickCleanOutcome) -> [QuickCleanCleanedCategory] {
        let reclaimed = outcome.reclaimedBytesByTarget

        return populatedCategories.compactMap { category in
            let reclaimedItems = category.items.compactMap { item -> QuickCleanItem? in
                guard let bytes = reclaimed[item.target], bytes > 0 else { return nil }
                return QuickCleanItem(target: item.target, bytes: bytes, title: item.title, detail: item.detail)
            }
            guard !reclaimedItems.isEmpty else { return nil }
            return QuickCleanCleanedCategory(
                id: category.id,
                name: category.name,
                icon: category.icon,
                tint: category.tint,
                domain: category.domain,
                safety: category.safety,
                reclaimedBytes: reclaimedItems.reduce(Int64(0)) { $0 + $1.bytes },
                reclaimedItems: reclaimedItems
            )
        }
    }
}
