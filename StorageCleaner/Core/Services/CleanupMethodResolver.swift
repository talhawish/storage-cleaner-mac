import Foundation

/// User preference for how regenerable content is removed. Stored in `UserDefaults` so the
/// Settings toggle (`@AppStorage`) and the cleanup service read the same value.
enum CleanupPreferences {
    static let deletesRegenerableItemsKey = "deletesRegenerableItemsPermanently"
    static let deletesRegenerableItemsDefault = true

    static var deletesRegenerableItemsPermanently: Bool {
        UserDefaults.standard.object(forKey: deletesRegenerableItemsKey) as? Bool
            ?? deletesRegenerableItemsDefault
    }
}

/// Decides how each cleanup item is removed. The confirmation UI and the cleanup service share
/// one resolver, so what the user previews is exactly what happens.
struct CleanupMethodResolver: Sendable {
    private let deletesRegenerableItemsPermanently: @Sendable () -> Bool
    private let isRegenerable: @Sendable (URL) -> Bool

    init(
        deletesRegenerableItemsPermanently: @escaping @Sendable () -> Bool,
        isRegenerable: @escaping @Sendable (URL) -> Bool = { RegenerableContentPolicy.isRegenerable($0) }
    ) {
        self.deletesRegenerableItemsPermanently = deletesRegenerableItemsPermanently
        self.isRegenerable = isRegenerable
    }

    /// Reads the user's Settings preference at the moment of each cleanup.
    static let live = CleanupMethodResolver(
        deletesRegenerableItemsPermanently: { CleanupPreferences.deletesRegenerableItemsPermanently }
    )

    /// Deletes everything right away, for a cleanup whose confirmation asked to skip the Trash.
    static let skippingTrash = CleanupMethodResolver(
        deletesRegenerableItemsPermanently: { true },
        isRegenerable: { _ in true }
    )

    func method(for url: URL) -> CleanupMethod {
        // Something already in the Trash can only be removed permanently.
        if Self.isInTrash(url) {
            return .deletePermanently
        }
        guard deletesRegenerableItemsPermanently(), isRegenerable(url) else {
            return .moveToTrash
        }
        return .deletePermanently
    }

    func plan(for urls: [URL], bytesByURL: [URL: Int64]) -> CleanupPlan {
        CleanupPlan(entries: urls.map { url in
            CleanupPlan.Entry(
                url: url,
                bytes: bytesByURL[url] ?? bytesByURL[url.standardizedFileURL] ?? 0,
                method: method(for: url)
            )
        })
    }

    static func isInTrash(_ url: URL) -> Bool {
        let path = url.normalizedFilesystemPath
        // The Trash folder itself counts: cleaning it removes its contents (see
        // `FileManagerCleanupService.expandingTrashRoots`).
        if CleanupRootGuard.trashRoots.contains(where: { $0.matchesFilesystemURL(url) || $0.isAncestor(of: url) }) {
            return true
        }
        // External volumes keep a per-user Trash at `/Volumes/<name>/.Trashes/<uid>/`.
        let components = (path as NSString).pathComponents
        return components.count > 5
            && components[1] == "Volumes"
            && components[3] == ".Trashes"
            && components[4] == String(getuid())
    }
}

/// What a cleanup will do, split by removal method. Built before confirmation so the sheet can
/// say exactly how much space frees immediately and how much waits in the Trash.
struct CleanupPlan: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let url: URL
        let bytes: Int64
        let method: CleanupMethod
    }

    let entries: [Entry]
    private let methodByURL: [URL: CleanupMethod]

    init(entries: [Entry]) {
        self.entries = entries
        methodByURL = Dictionary(entries.map { ($0.url, $0.method) }, uniquingKeysWith: { first, _ in first })
    }

    func method(for url: URL) -> CleanupMethod? {
        methodByURL[url]
    }

    func entries(using method: CleanupMethod) -> [Entry] {
        entries.filter { $0.method == method }
    }

    func bytes(using method: CleanupMethod) -> Int64 {
        entries(using: method).reduce(0) { $0 + $1.bytes }
    }

    func itemCount(using method: CleanupMethod) -> Int {
        entries(using: method).count
    }

    var totalBytes: Int64 {
        entries.reduce(0) { $0 + $1.bytes }
    }

    /// The single method used by every entry, or `nil` for a mixed plan.
    var uniformMethod: CleanupMethod? {
        let methods = Set(entries.map(\.method))
        return methods.count == 1 ? methods.first : nil
    }
}
