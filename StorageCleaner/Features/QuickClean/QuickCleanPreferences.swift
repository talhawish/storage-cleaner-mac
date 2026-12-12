import Foundation

/// Which `CleanupOption`s Quick Clean sweeps. The single source of truth for both the Quick Clean
/// scanner and the "Safe to Delete" settings screen.
///
/// Besides the enabled IDs it records every option ID the user has *seen*. That is what lets a
/// release add a new safe-by-default option and have it switched on for existing users, while an
/// option the user turned off stays off, and lets "everything disabled" be a real choice instead
/// of being mistaken for a first launch.
struct QuickCleanPreferences {
    static let enabledKey = "enabledCleanupOptions"
    static let knownKey = "knownCleanupOptions"

    /// Every option that shipped before `knownCleanupOptions` was recorded (≤ 0.6.0). A stored
    /// selection without a known list was made against exactly these.
    static let legacyOptionIDs: Set<String> = [
        "xcode-derived", "xcode-archives", "swiftpm-checkouts", "node-modules", "gradle-cache",
        "maven-repository", "flutter-cache", "cargo-cache", "pip-cache", "composer-cache", "ruby-cache",
        "nuget-cache", "go-cache", "homebrew-cache", "dev-tool-caches", "browser-cache", "system-logs",
        "ai-model-cache", "trash", "tmp-files", "ios-device-support"
    ]

    private let defaults: UserDefaults
    private let allIDs: Set<String>
    private let defaultIDs: Set<String>

    init(
        defaults: UserDefaults = .standard,
        allIDs: Set<String> = CleanupOptionsRegistry.allIDs,
        defaultIDs: Set<String> = CleanupOptionsRegistry.safeByDefaultIDs
    ) {
        self.defaults = defaults
        self.allIDs = allIDs
        self.defaultIDs = defaultIDs
    }

    var enabledOptionIDs: Set<String> {
        let storedKnown = Self.ids(defaults.string(forKey: Self.knownKey))
        // Releases before the known list treated an empty selection as "use the defaults".
        guard let stored = Self.ids(defaults.string(forKey: Self.enabledKey)),
              !(stored.isEmpty && storedKnown == nil) else {
            return defaultIDs
        }
        let known = storedKnown ?? Self.legacyOptionIDs
        let newDefaults = defaultIDs.subtracting(known)
        return stored.intersection(allIDs).union(newDefaults)
    }

    func setEnabledOptionIDs(_ ids: Set<String>) {
        defaults.set(ids.intersection(allIDs).sorted().joined(separator: ","), forKey: Self.enabledKey)
        defaults.set(allIDs.sorted().joined(separator: ","), forKey: Self.knownKey)
    }

    /// `nil` when nothing was ever stored; an empty set when the user disabled every option.
    private static func ids(_ raw: String?) -> Set<String>? {
        guard let raw else { return nil }
        return Set(raw.components(separatedBy: ",").filter { !$0.isEmpty })
    }
}
