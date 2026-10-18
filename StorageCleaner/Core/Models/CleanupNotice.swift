import Foundation

/// The confirmation shown after a successful cleanup. It separates space that is free right away
/// from space that only moved to the Trash, because trashed files stay allocated on the same disk
/// until the Trash is emptied.
struct CleanupNotice: Identifiable, Equatable {
    let id = UUID()
    let freedBytes: Int64
    let freedCount: Int
    let trashedBytes: Int64
    let trashedCount: Int

    /// `nil` when nothing was removed, so callers never announce an empty cleanup.
    init?(freedBytes: Int64, freedCount: Int, trashedBytes: Int64, trashedCount: Int) {
        guard freedCount + trashedCount > 0 else { return nil }
        self.freedBytes = freedBytes
        self.freedCount = freedCount
        self.trashedBytes = trashedBytes
        self.trashedCount = trashedCount
    }

    init?(result: CleanupResult) {
        self.init(
            freedBytes: result.bytesReclaimed(using: .deletePermanently),
            freedCount: result.deletedCount(using: .deletePermanently),
            trashedBytes: result.bytesReclaimed(using: .moveToTrash),
            trashedCount: result.deletedCount(using: .moveToTrash)
        )
    }

    var headline: String {
        if freedCount > 0 {
            return "Freed \(StorageFormatting.bytes(freedBytes))"
        }
        return "Moved \(StorageFormatting.bytes(trashedBytes)) to Trash"
    }

    var detail: String {
        let freed = "\(CleanupPlanCopy.items(freedCount)) deleted"
        let trashedSuffix = "Empty the Trash to free that space."
        switch (freedCount > 0, trashedCount > 0) {
        case (true, true):
            return "\(freed). \(CleanupPlanCopy.items(trashedCount)) "
                + "(\(StorageFormatting.bytes(trashedBytes))) moved to Trash. \(trashedSuffix)"
        case (true, false):
            return "\(freed). The space is available now."
        default:
            return "\(CleanupPlanCopy.items(trashedCount)) can be restored from the Trash. \(trashedSuffix)"
        }
    }

    var symbolName: String {
        freedCount > 0 ? "checkmark.circle.fill" : CleanupMethod.moveToTrash.symbolName
    }
}
