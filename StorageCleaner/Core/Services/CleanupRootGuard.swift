import Foundation

/// Last line of defense for every file cleanup: refuses to remove a location the system or the
/// user's account depends on, or any ancestor of one. Scanners should never offer these, but a
/// cleanup option that resolves to a root folder (e.g. `~/Downloads`) must fail closed rather
/// than trash the whole folder.
enum CleanupRootGuard {
    static func refuses(_ url: URL) -> Bool {
        let path = url.normalizedFilesystemPath
        if essentialPaths.contains(path) {
            return true
        }
        // A volume root such as `/Volumes/Backup`.
        let components = (path as NSString).pathComponents
        if components.count <= 3, components.dropFirst().first == "Volumes" {
            return true
        }
        // An ancestor of an essential location would take it along.
        return essentialPaths.contains { $0.hasPrefix(path + "/") }
    }

    /// The per-user Trash folders whose *contents* may be removed, but never the folder itself.
    static var trashRoots: [URL] {
        [UserHomeDirectory.url.appending(path: ".Trash", directoryHint: .isDirectory)]
    }

    private static let essentialPaths: Set<String> = {
        let home = UserHomeDirectory.url
        let homeFolders = [
            "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public",
            "Applications", "Library", ".Trash",
            "Library/Caches", "Library/Application Support", "Library/Preferences",
            "Library/Containers", "Library/Group Containers", "Library/Logs",
            "Library/Mobile Documents", "Library/Developer", "Library/Developer/CoreSimulator",
            "Library/Developer/Xcode"
        ].map { home.appending(path: $0, directoryHint: .isDirectory).normalizedFilesystemPath }
        let systemFolders = [
            "/", "/Applications", "/Library", "/System", "/Users", "/Volumes", "/private",
            "/usr", "/usr/local", "/opt", "/opt/homebrew"
        ]
        return Set(homeFolders + systemFolders + [home.normalizedFilesystemPath])
    }()
}
