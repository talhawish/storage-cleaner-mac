import Foundation

/// How one cleanup item leaves the disk.
///
/// Moving to Trash keeps an item restorable, but the Trash lives on the same volume, so it frees
/// **no** space until the Trash is emptied. Regenerable developer content (caches, build outputs,
/// package stores) is rebuilt automatically by its tool, so routing it through the Trash only
/// postpones the space the user asked for. `CleanupMethodResolver` decides per item.
enum CleanupMethod: String, CaseIterable, Sendable {
    /// Removed immediately; the space is available as soon as cleanup finishes.
    case deletePermanently
    /// Moved to the user's Trash; restorable until the Trash is emptied.
    case moveToTrash

    var title: String {
        switch self {
        case .deletePermanently: "Delete immediately"
        case .moveToTrash: "Move to Trash"
        }
    }

    var symbolName: String {
        switch self {
        case .deletePermanently: "bolt.fill"
        case .moveToTrash: "trash.fill"
        }
    }

    /// Past-tense outcome used in result copy ("4 items deleted").
    var pastTenseVerb: String {
        switch self {
        case .deletePermanently: "deleted"
        case .moveToTrash: "moved to Trash"
        }
    }
}
