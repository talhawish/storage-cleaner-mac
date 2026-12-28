import Foundation

/// Recognizes content that its owning tool rebuilds automatically: caches, build outputs, and
/// package-manager stores. Only these may skip the Trash (see `CleanupMethodResolver`).
///
/// The policy is deliberately an allowlist and errs toward `false`: anything it does not
/// recognize — installed toolchains, SDKs, virtual environments, AI models, archives, user files —
/// keeps going to the Trash so it stays restorable.
enum RegenerableContentPolicy {
    /// A location whose contents are regenerable. When `includesRoot` is `false` only items
    /// *inside* the root qualify (e.g. `~/Library/Caches` itself is never removed, its children
    /// are).
    private struct Root {
        let url: URL
        let includesRoot: Bool
    }

    /// Project-local artifact folders, recognized by name and only when a sibling manifest proves
    /// the owning build tool can recreate them (a lone folder called `build` is not enough).
    private struct ProjectArtifact {
        let manifests: Set<String>
        let manifestExtensions: Set<String>

        init(manifests: Set<String>, manifestExtensions: Set<String> = []) {
            self.manifests = manifests
            self.manifestExtensions = manifestExtensions
        }
    }

    static func isRegenerable(_ url: URL, fileManager: FileManager = .default) -> Bool {
        let standardized = url.standardizedFileURL
        if roots.contains(where: { matches(standardized, root: $0) }) {
            return true
        }
        let name = standardized.lastPathComponent
        if unambiguousArtifactNames.contains(name) {
            return true
        }
        if AndroidStudioCacheDiscovery.isEmulatorSnapshotFolder(standardized) {
            return true
        }
        // A build folder qualifies only while everything in it is build output: one exported
        // archive or hand-made file inside sends the whole folder to the Trash instead.
        if isBuildFolder(standardized, fileManager: fileManager) {
            return BuildOutputInspector.inspect(standardized, fileManager: fileManager).isFullyRemovable
        }
        return isRemovablePartOfBuildFolder(standardized, fileManager: fileManager)
    }

    /// `true` when `url` is a build or dependency folder its own tool writes: a known name beside
    /// the tool's manifest, or a DerivedData / SwiftPM clone folder recognized by its structure.
    /// Says nothing about what else was put inside; `BuildOutputInspector` does.
    static func isBuildFolder(_ url: URL, fileManager: FileManager = .default) -> Bool {
        let standardized = url.standardizedFileURL
        if let artifact = projectArtifacts[standardized.lastPathComponent],
           hasManifest(artifact, in: standardized.deletingLastPathComponent(), fileManager: fileManager) {
            return true
        }
        return BuildOutputInspector.isDerivedData(standardized, fileManager: fileManager)
            || BuildOutputInspector.isSwiftPackageClones(standardized, fileManager: fileManager)
    }

    /// `true` for tool output inside a build folder that also holds something worth keeping, so
    /// the output can be deleted around it.
    private static func isRemovablePartOfBuildFolder(_ url: URL, fileManager: FileManager) -> Bool {
        var ancestor = url.deletingLastPathComponent()
        while ancestor.pathComponents.count > 1 {
            if isBuildFolder(ancestor, fileManager: fileManager) {
                return BuildOutputInspector.inspect(ancestor, fileManager: fileManager).removable
                    .contains { $0.matchesFilesystemURL(url) }
            }
            ancestor = ancestor.deletingLastPathComponent()
        }
        return false
    }

    // MARK: - Locations

    private static var roots: [Root] {
        let apple = DependencyPaths.Apple.self
        let fullRoots: [URL] = [
            apple.derivedData,
            DependencyPaths.home(".npm"),
            DependencyPaths.home("Library/pnpm/store"),
            DependencyPaths.home("Library/Caches/pnpm"),
            DependencyPaths.home(".local/share/pnpm/store"),
            DependencyPaths.home(".pnpm-store"),
            DependencyPaths.home(".cache/yarn"),
            DependencyPaths.home(".yarn/berry/cache"),
            DependencyPaths.home(".yarn/berry/metadata"),
            DependencyPaths.home(".bun/install/cache"),
            DependencyPaths.home(".cache/pip"),
            DependencyPaths.home(".cache/uv"),
            DependencyPaths.home(".cargo/registry"),
            DependencyPaths.home(".cargo/git"),
            DependencyPaths.home("go/pkg/mod"),
            DependencyPaths.home(".composer/cache"),
            // Only downloaded packages: `.pub-cache/bin` and `global_packages` hold global
            // activations the user installed on purpose.
            DependencyPaths.home(".pub-cache/hosted"),
            DependencyPaths.home(".pub-cache/git")
        ] + apple.deviceSupportRoots + gradleCaches + apple.regenerableCaches + DeveloperToolCaches.paths
            + DependencyPaths.Python.downloadCaches + DependencyPaths.Ruby.downloadCaches
            + DependencyPaths.DotNet.downloadCaches
        // Device Support folders are recreated by Xcode the next time a device connects, so the
        // roots themselves may go too; `~/Library/Caches` itself must stay.
        let childOnlyRoots: [URL] = [SystemJunkPaths.caches]
        return fullRoots.map { Root(url: $0, includesRoot: true) }
            + childOnlyRoots.map { Root(url: $0, includesRoot: false) }
    }

    /// Gradle's caches and wrapper distributions. `~/.m2/repository` is deliberately excluded:
    /// it can hold `mvn install`-ed artifacts that exist nowhere else.
    private static var gradleCaches: [URL] {
        DependencyPaths.Gradle.cacheDirs.filter { !$0.path.hasSuffix("/.m2/repository") }
    }

    /// Bytecode and tool caches whose names are not used for anything else.
    private static let unambiguousArtifactNames: Set<String> = [
        "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox"
    ]

    private static let gradleManifests: Set<String> = [
        "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "gradlew"
    ]

    private static let projectArtifacts: [String: ProjectArtifact] = [
        "node_modules": ProjectArtifact(manifests: ["package.json"]),
        ".next": ProjectArtifact(manifests: ["package.json"]),
        ".nuxt": ProjectArtifact(manifests: ["package.json"]),
        ".turbo": ProjectArtifact(manifests: ["package.json"]),
        ".svelte-kit": ProjectArtifact(manifests: ["package.json"]),
        ".parcel-cache": ProjectArtifact(manifests: ["package.json"]),
        ".vite": ProjectArtifact(manifests: ["package.json"]),
        ".output": ProjectArtifact(manifests: ["package.json"]),
        ".quasar": ProjectArtifact(manifests: ["package.json"]),
        ".expo": ProjectArtifact(manifests: ["package.json"]),
        ".metro-cache": ProjectArtifact(manifests: ["package.json"]),
        "Pods": ProjectArtifact(manifests: ["Podfile"]),
        ".build": ProjectArtifact(manifests: ["Package.swift"]),
        "target": ProjectArtifact(manifests: ["Cargo.toml", "pom.xml"]),
        "build": ProjectArtifact(manifests: gradleManifests.union(["pubspec.yaml", "Podfile"])),
        ".gradle": ProjectArtifact(manifests: gradleManifests),
        ".cxx": ProjectArtifact(manifests: gradleManifests),
        ".dart_tool": ProjectArtifact(manifests: ["pubspec.yaml"]),
        // Godot re-imports every asset into `.godot` when the project is next opened.
        ".godot": ProjectArtifact(manifests: ["project.godot"]),
        // `composer install` restores `vendor` exactly only when a lock file pins it.
        "vendor": ProjectArtifact(manifests: ["composer.lock"]),
        "bin": ProjectArtifact(manifests: [], manifestExtensions: dotNetProjectExtensions),
        "obj": ProjectArtifact(manifests: [], manifestExtensions: dotNetProjectExtensions)
    ]

    private static let dotNetProjectExtensions: Set<String> = ["csproj", "fsproj", "vbproj"]

    // MARK: - Matching

    private static func matches(_ url: URL, root: Root) -> Bool {
        if root.includesRoot, url.matchesFilesystemURL(root.url) {
            return true
        }
        return root.url.isAncestor(of: url)
    }

    private static func hasManifest(
        _ artifact: ProjectArtifact,
        in directory: URL,
        fileManager: FileManager
    ) -> Bool {
        if artifact.manifests.contains(where: {
            fileManager.fileExists(atPath: directory.appending(path: $0).path)
        }) {
            return true
        }
        guard !artifact.manifestExtensions.isEmpty,
              let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
            return false
        }
        return names.contains { name in
            artifact.manifestExtensions.contains((name as NSString).pathExtension.lowercased())
        }
    }
}
