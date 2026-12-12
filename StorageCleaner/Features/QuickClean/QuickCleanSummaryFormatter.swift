import Foundation

/// Renders the one-line summary of a Quick Clean run for the success screen: what is free now,
/// what only moved to the Trash, and what failed.
enum QuickCleanSummaryFormatter {
    static func summary(for outcome: QuickCleanOutcome) -> String {
        if outcome.cleanedCount == 0 && outcome.failedCount == 0 {
            return "Nothing was removed"
        }
        var parts: [String] = []
        if outcome.freedCount > 0 {
            parts.append("Freed \(StorageFormatting.bytes(outcome.freedBytes))")
        }
        if outcome.trashedCount > 0 {
            parts.append("Moved \(StorageFormatting.bytes(outcome.trashedBytes)) to Trash")
        }
        if outcome.failedCount > 0 {
            parts.append("\(CleanupPlanCopy.items(outcome.failedCount)) could not be cleaned")
        }
        return parts.joined(separator: " · ")
    }
}
