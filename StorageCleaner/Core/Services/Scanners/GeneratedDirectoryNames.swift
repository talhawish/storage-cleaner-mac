import Foundation

/// Single source of truth for tool-managed directory names whose contents are
/// never loose user files. Traversals prune them and path-safety policies
/// extend them, so every scanner agrees on what counts as generated payload.
enum GeneratedDirectoryNames {
    /// VCS metadata, package-manager installs, and per-project virtualenvs.
    static let dependencyPayloads: Set<String> = [
        ".build", ".git", ".gradle", ".swiftpm", ".venv",
        "Pods", "node_modules", "vendor", "venv"
    ]

    /// Directories user-folder file walks (`DirectorySnapshotCache`,
    /// `FileSystemCollector.collectFiles`) never descend into. Every consumer
    /// of those walks either already rejects files under these names or is
    /// looking for user media/installers that never live there. `build` and
    /// `target` are deliberately absent: Android packages and large build
    /// artifacts surface from them.
    static let userFileWalkPruned: Set<String> = dependencyPayloads.union(["DerivedData"])
}
