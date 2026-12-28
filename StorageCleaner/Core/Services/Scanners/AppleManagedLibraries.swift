import Foundation

/// Personal and system stores that macOS and Apple's own apps manage: photos, music, mail, iCloud
/// Drive, keychains, and so on. No scan opens them. Removing a file inside one breaks the store,
/// and macOS halts the scan with a permission prompt for many of them until the user answers it.
enum AppleManagedLibraries {
    /// `~/Music` is skipped whole: macOS guards more in it than the library, and no category
    /// reports anything from there.
    private static let mediaPaths = ["Music", "Movies/TV", "Pictures/Photo Booth Library"]

    /// Folders macOS creates directly in `~/Library`. Folders that developers clean, such as
    /// `Developer`, `Caches`, and `Application Support`, are deliberately absent.
    private static let libraryFolderNames: Set<String> = [
        "Accessibility", "Accounts", "AppleMediaServices", "Application Scripts", "Assistant",
        "Assistants", "Autosave Information", "Biome", "Calendars", "CallServices", "CloudStorage",
        "Contacts", "ContainerManager", "Cookies", "CoreFollowUp", "Daemon Containers",
        "DataDeliveryServices", "DoNotDisturb", "DuetExpertCenter", "Finance", "FinanceBackup",
        "FrontBoard", "GameKit", "GroupContainersAlias", "HTTPStorages", "HomeKit",
        "IdentityServices", "IntelligencePlatform", "Intents", "KeyboardServices", "Keychains",
        "LanguageModeling", "LockdownMode", "Mail", "MediaAnalysis", "Messages", "Metadata",
        "Mobile Documents", "Passes", "PersonalizationPortrait", "Photos", "PrivateCloudCompute",
        "Reminders", "ResponseKit", "Safari", "SafariSafeBrowsing", "Sharing", "Shortcuts",
        "Spotlight", "StatusKit", "Suggestions", "Translation", "Trial", "UnifiedAssetFramework",
        "Weather", "WebKit", "homeenergyd", "studentd"
    ]

    private static let appleIdentifierPrefix = "com.apple."
    private static let photoLibrarySuffix = ".photoslibrary"
    private static let mediaNames = Set(mediaPaths.map { ($0 as NSString).lastPathComponent })

    /// `true` for the store's top folder, so a walk can skip it before opening it. The name is
    /// compared first, which keeps this cheap for the millions of other folders a walk visits.
    static func isLibrary(_ url: URL, home: URL = UserHomeDirectory.url) -> Bool {
        let name = url.lastPathComponent
        if name.hasSuffix(photoLibrarySuffix) { return true }
        if mediaNames.contains(name) {
            let path = url.standardizedFileURL.path
            return mediaPaths.contains { path == home.appending(path: $0).standardizedFileURL.path }
        }
        guard libraryFolderNames.contains(name) || name.hasPrefix(appleIdentifierPrefix) else { return false }
        return url.standardizedFileURL.deletingLastPathComponent().path
            == home.appending(path: "Library").standardizedFileURL.path
    }
}
