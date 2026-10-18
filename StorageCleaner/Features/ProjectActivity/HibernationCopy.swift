import Foundation

/// Hibernation wording that follows the "Delete caches and build output immediately" setting, so
/// every hibernate surface describes what `ProjectHibernationService` will actually do.
enum HibernationCopy {
    private static var deletesImmediately: Bool {
        CleanupPreferences.deletesRegenerableItemsPermanently
    }

    /// e.g. "delete 1.2 GB of regenerable dependencies" — lowercase for use mid-sentence unless
    /// `sentenceCase` is set.
    static func removal(of bytes: Int64, sentenceCase: Bool = false) -> String {
        let amount = "\(StorageFormatting.bytes(bytes)) of regenerable dependencies"
        let verb = deletesImmediately ? "delete" : "move"
        let phrase = deletesImmediately ? "\(verb) \(amount)" : "\(verb) \(amount) to the Trash"
        return sentenceCase ? phrase.prefix(1).uppercased() + phrase.dropFirst() : phrase
    }

    static var removalHelp: String {
        deletesImmediately
            ? "Delete regenerable dependencies to free their space, keeping your source."
            : "Move regenerable dependencies to the Trash, keeping your source."
    }

    static var confirmTitle: String {
        deletesImmediately ? "Delete Dependencies" : "Move Dependencies to Trash"
    }

    static var rebuildNote: String {
        deletesImmediately
            ? "Dependencies rebuild with a single install command."
            : "Removed dependencies are in the Trash until you empty it, and rebuild with a single install command."
    }
}
