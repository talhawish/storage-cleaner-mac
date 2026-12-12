import Foundation

/// Every category Quick Clean can sweep, in display order. The option definitions live in
/// `CleanupOptionsRegistry+Options.swift`; this file holds the lookups shared by Quick Clean,
/// Settings, and the cleanup audit.
enum CleanupOptionsRegistry {
    static let allOptions: [CleanupOption] = developerToolOptions
        + projectOptions
        + cacheOptions
        + systemOptions
        + emulatorOptions

    static var allIDs: Set<String> {
        Set(allOptions.map(\.id))
    }

    static var safeByDefaultIDs: Set<String> {
        Set(allOptions.filter(\.isSafeByDefault).map(\.id))
    }

    static func options(for category: CleanupOption.Category) -> [CleanupOption] {
        allOptions.filter { $0.category == category }
    }

    static func option(byID id: String) -> CleanupOption? {
        allOptions.first { $0.id == id }
    }

    static var categories: [CleanupOption.Category] {
        CleanupOption.Category.allCases.filter { category in
            allOptions.contains { $0.category == category }
        }
    }

    /// Resolves the canonical `StorageFindingKind` for `url`: the first registered option whose
    /// `paths` entry is a parent of (or equal to) the URL, else the dependency kind of a project
    /// artifact folder (`node_modules` → Node.js, `target` → Rust, …). Used to attribute Quick
    /// Clean cleanups — and any URL-based delete that runs without a matching dashboard finding —
    /// to the correct audit kind. Returns `nil` when nothing claims the path; callers decide
    /// whether to fall back to `.junkFiles` or skip.
    static func storageKind(forURL url: URL) -> StorageFindingKind? {
        let standardized = url.standardizedFileURL.path
        for option in allOptions {
            for path in option.paths {
                let expanded = UserHomeDirectory.expandingTilde(in: path)
                guard !expanded.isEmpty else { continue }
                if standardized == expanded || standardized.hasPrefix(expanded + "/") {
                    return option.storageKind
                }
            }
        }
        return ProjectArtifactAuditKind.kind(forArtifactAt: url)
    }
}

/// Maps a project dependency or build folder to the finding kind its cleanup is recorded under,
/// so the audit log says "Rust dependencies" for a `target` folder instead of "Junk files".
enum ProjectArtifactAuditKind {
    static func kind(forArtifactAt url: URL) -> StorageFindingKind? {
        kindsByFolderName[url.standardizedFileURL.lastPathComponent]
    }

    private static let kindsByFolderName: [String: StorageFindingKind] = {
        var kinds: [String: StorageFindingKind] = [:]
        let groups: [(StorageFindingKind, [String])] = [
            (.nodeDependencies, [
                "node_modules", ".next", ".nuxt", ".output", ".turbo", ".quasar", ".vite", ".svelte-kit",
                ".parcel-cache", ".expo", ".metro-cache"
            ]),
            (.rustDependencies, ["target"]),
            (.xcodeArtifacts, [".build", "Pods", "DerivedData", "Carthage"]),
            (.gradleDependencies, [".gradle", ".cxx", "build"]),
            (.flutterArtifacts, [".dart_tool"]),
            (.phpDependencies, ["vendor"]),
            (.pythonDependencies, [
                "venv", ".venv", "env", "__pycache__", ".tox", ".eggs", ".mypy_cache", ".pytest_cache",
                ".ruff_cache"
            ]),
            (.dotnetDependencies, ["bin", "obj"]),
            (.rubyDependencies, ["bundle", ".bundle"])
        ]
        for (kind, names) in groups {
            for name in names { kinds[name] = kind }
        }
        return kinds
    }()
}
