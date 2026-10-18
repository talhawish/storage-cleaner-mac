import Foundation

/// Confirmation wording derived from a `CleanupPlan`, shared by every file-cleanup confirmation so
/// the title, button, and explanation always describe what will actually happen.
struct CleanupPlanCopy: Equatable {
    let title: String
    let subtitle: String
    let confirmTitle: String
    let confirmSymbolName: String

    /// `plan` is `nil` while the plan is still being resolved off the main actor.
    init(plan: CleanupPlan?, itemCount: Int) {
        let items = Self.items(itemCount)
        switch plan?.uniformMethod {
        case .deletePermanently:
            title = "Delete \(items)"
            subtitle = "These are caches, build output, or items already in the Trash. "
                + "They are deleted right away so the space is freed immediately."
            confirmTitle = "Delete Now"
            confirmSymbolName = "xmark.bin.fill"
        case .moveToTrash:
            title = "Move \(items) to Trash"
            subtitle = "You can restore them from the Trash until you empty it."
            confirmTitle = "Move to Trash"
            confirmSymbolName = "trash.fill"
        case nil:
            title = "Clean up \(items)"
            subtitle = "Regenerable caches and build output are deleted right away. "
                + "Everything else moves to the Trash so you can restore it."
            confirmTitle = "Clean Up"
            confirmSymbolName = "sparkles"
        }
    }

    static func items(_ count: Int) -> String {
        "\(count) \(count == 1 ? "item" : "items")"
    }
}
