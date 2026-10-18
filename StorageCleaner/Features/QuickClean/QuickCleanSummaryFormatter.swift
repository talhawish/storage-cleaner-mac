import Foundation

/// Renders a one-line summary of a Quick Clean cleanup result. Used by the
/// success screen and the success card on the dashboard. Kept module-internal
/// (not `private`) because both `QuickCleanView` and `QuickCleanSuccessView`
/// need it.
enum QuickCleanSummaryFormatter {
    static func summary(for result: CleanupResult) -> String {
        if result.deletedCount == 0 && result.failedCount == 0 {
            return "Nothing was removed"
        }
        var parts: [String] = []
        let freed = result.bytesReclaimed(using: .deletePermanently)
        let trashed = result.bytesReclaimed(using: .moveToTrash)
        if result.deletedCount(using: .deletePermanently) > 0 {
            parts.append("Freed \(StorageFormatting.bytes(freed))")
        }
        if result.deletedCount(using: .moveToTrash) > 0 {
            parts.append("Moved \(StorageFormatting.bytes(trashed)) to Trash")
        }
        if result.failedCount > 0 {
            parts.append("\(CleanupPlanCopy.items(result.failedCount)) could not be cleaned")
        }
        return parts.joined(separator: " · ")
    }
}
