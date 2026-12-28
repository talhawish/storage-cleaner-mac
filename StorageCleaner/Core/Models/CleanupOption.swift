import SwiftUI

/// One category Quick Clean can sweep. Most options are a fixed list of cache folders (`paths`);
/// the rest discover their items at scan time (`source`) — project build output, Docker's
/// reclaimable data, unavailable simulators — so Quick Clean covers everything a developer's
/// machine accumulates, not only global caches.
struct CleanupOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let description: String
    let icon: String
    let iconColor: String
    let domain: StorageDomain
    let safety: CleanupSafety
    let paths: [String]
    let isSafeByDefault: Bool
    let category: Category
    /// The canonical `StorageFindingKind` this option's cleanup belongs to. Drives the audit
    /// trail's `kind` for cleanups that happen without a matching dashboard finding (e.g. Quick
    /// Clean run before any scan, or a manual URL delete). `.junkFiles` is the catch-all for
    /// options that don't have a dedicated finding kind.
    let storageKind: StorageFindingKind
    /// Where the option's items come from. `.paths` (the default) offers each existing entry of
    /// `paths` as one item.
    let source: Source

    init(
        id: String,
        name: String,
        description: String,
        icon: String,
        iconColor: String,
        domain: StorageDomain,
        safety: CleanupSafety,
        paths: [String],
        isSafeByDefault: Bool,
        category: Category,
        storageKind: StorageFindingKind,
        source: Source = .paths
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.icon = icon
        self.iconColor = iconColor
        self.domain = domain
        self.safety = safety
        self.paths = paths
        self.isSafeByDefault = isSafeByDefault
        self.category = category
        self.storageKind = storageKind
        self.source = source
    }

    enum Category: String, CaseIterable, Sendable {
        case developerTools = "Developer Tools"
        case projects = "Projects"
        case caches = "Caches"
        case system = "System"
        case emulators = "Emulators"

        var symbolName: String {
            switch self {
            case .developerTools: "chevron.left.forwardslash.chevron.right"
            case .projects: "folder.fill.badge.gearshape"
            case .caches: "archivebox.fill"
            case .system: "gearshape.fill"
            case .emulators: "apps.iphone"
            }
        }

        var tint: Color {
            switch self {
            case .developerTools: AppTheme.accent
            case .projects: AppTheme.indigo
            case .caches: AppTheme.orange
            case .system: .secondary
            case .emulators: AppTheme.mint
            }
        }
    }

    /// How an option finds what to clean.
    enum Source: Hashable, Sendable {
        /// Each existing entry of `paths` is one item.
        case paths
        /// Model stores discovered inside `paths` (never the app data around them).
        case aiModelStores
        /// `paths`, plus Android Studio's versioned cache folders and the quick-boot snapshots of
        /// emulators that are not running.
        case androidStudio
        /// Dependency and build folders of projects untouched for the inactivity threshold.
        case inactiveProjects(ProjectArtifactGroup)
        /// Build output of every project not in use right now, however recently it was edited.
        case projectBuildOutput(BuildOutputGroup)
        /// Docker build cache and dangling images, reclaimed through the Docker CLI.
        case docker
        /// Simulator devices whose runtime is no longer installed, deleted with `simctl`.
        case unavailableSimulators
        /// Every other simulator and Android virtual device that isn't running.
        case simulatorsAndEmulators
    }

    /// Splits what sits in a project's build folders.
    enum BuildOutputGroup: Hashable, Sendable {
        /// Tool output: deleted, and recreated by the next build or install.
        case regenerable
        /// Archives, IPAs, and app bundles of shipped builds: moved to the Trash.
        case releaseBundles
    }

    /// Splits inactive-project folders by how safely they come back.
    enum ProjectArtifactGroup: Hashable, Sendable {
        /// Dependencies and build output the project's own tool recreates exactly
        /// (`RegenerableContentPolicy`): deleted so the space is freed now.
        case regenerable
        /// Virtual environments, `dist` folders, and unpinned vendor trees: they can usually be
        /// rebuilt, but not guaranteed identically, so they move to the Trash.
        case restorable
    }
}

extension CleanupOption {
    /// The option's tint in cleanup lists: its domain color, falling back to its palette color
    /// for domains without one.
    var resolvedTint: Color {
        let domainColor = AppTheme.color(for: domain)
        guard domainColor == .secondary else { return domainColor }
        return paletteTint
    }

    /// The option's own palette color, used by the Settings list.
    var paletteTint: Color {
        Self.tintPalette[iconColor, default: .secondary]
    }

    private static let tintPalette: [String: Color] = [
        "blue": AppTheme.accent, "cyan": AppTheme.cyan, "mint": AppTheme.mint,
        "orange": AppTheme.orange, "pink": AppTheme.pink, "rose": AppTheme.rose,
        "indigo": AppTheme.indigo, "teal": AppTheme.teal, "violet": AppTheme.violet,
        "yellow": .yellow, "red": .red, "green": .green, "purple": AppTheme.violet,
        "gray": .gray
    ]
}
