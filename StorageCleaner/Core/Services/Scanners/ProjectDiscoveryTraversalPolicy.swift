import Foundation

/// Shared pruning rules for project and nested-component discovery.
/// These directories contain VCS metadata, generated output, or installed
/// dependencies rather than independently maintained project source.
enum ProjectDiscoveryTraversalPolicy {
    private static let generatedDirectoryNames: Set<String> = [
        ".git", ".hg", ".svn", ".idea", ".vscode", ".firebase",
        "node_modules", "Pods", "DerivedData", ".dart_tool", ".pub-cache",
        ".gradle", ".cxx", ".build", ".swiftpm", ".nuxt", ".next",
        ".output", ".turbo", ".quasar", ".cache", ".expo", ".metro-cache",
        "vendor", ".npm", ".yarn", ".pnpm-store", ".bun", ".cargo",
        ".rustup", ".pyenv", ".nvm", ".volta", ".fnm", ".sdkman",
        ".rbenv", ".rvm", ".composer", ".gem", ".bundle", ".m2",
        ".nuget", ".dotnet", ".tox", ".venv", "venv"
    ]

    private static let componentOnlyDirectoryNames: Set<String> = [
        "target", "dist", "build", "bin", "obj"
    ]

    /// macOS app-data stores under any `Library` folder. Projects never live
    /// there, yet sandboxed containers alone can hold hundreds of thousands of
    /// entries the Home search would otherwise walk without depth limit.
    private static let libraryDataDirectoryNames: Set<String> = [
        "Caches", "Containers", "Group Containers", "Application Support"
    ]

    /// Non-generated Home folders that never hold maintained projects.
    private static let homeOnlySkippedDirectoryNames: Set<String> = [".Trash"]

    /// `true` for anything inside a folder that holds installed software or app data rather than
    /// the user's projects: `~/Library`, `~/Applications`, and hidden folders directly in Home.
    /// The `node_modules` inside `~/.vscode/extensions/…` *is* the extension; nothing reinstalls
    /// it, so cleanup must never treat it as a project's dependencies.
    static func isToolInstallation(_ url: URL, home: URL = UserHomeDirectory.url) -> Bool {
        let homeComponents = home.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.count > homeComponents.count, components.starts(with: homeComponents) else { return false }
        let topLevel = components[homeComponents.count]
        return topLevel.hasPrefix(".") || topLevel == "Library" || topLevel == "Applications"
    }

    /// Path-only Home-search pruning: no filesystem access. Callers then read
    /// the directory once and apply `isFlutterSDKCheckout(_:contents:fileManager:)`.
    static func shouldSkipHomeSearch(at directory: URL) -> Bool {
        let name = directory.lastPathComponent
        return generatedDirectoryNames.contains(name)
            || homeOnlySkippedDirectoryNames.contains(name)
            || isLibraryDataDirectory(directory)
            || isToolchainCacheDirectory(directory)
            || AppleManagedLibraries.isLibrary(directory)
    }

    /// Path-only component pruning; pair with `isFlutterSDKCheckout` after
    /// listing the directory.
    static func shouldSkipComponent(at directory: URL, rootTechnology: ProjectTechnology) -> Bool {
        let name = directory.lastPathComponent
        guard !generatedDirectoryNames.contains(name),
              !componentOnlyDirectoryNames.contains(name),
              !isToolchainCacheDirectory(directory) else {
            return true
        }

        switch rootTechnology {
        case .flutter:
            return ["android", "ios", "linux", "macos", "web", "windows"].contains(name)
        case .reactNative:
            return ["android", "ios"].contains(name)
        case .dotNet:
            return name == "packages"
        default:
            return false
        }
    }

    /// A cloned Flutter SDK: `bin/flutter`, `engine/` or `dev/`, `packages/` or the repo-root
    /// `dartdoc_options.yaml`, and either the framework
    /// (`packages/flutter/lib`) or the SDK-only `bin/internal/engine.version` stamp — a partial or
    /// locally pruned clone without `packages/` must still be recognised, or its integration-test
    /// apps surface as dozens of fake projects. Gated on the caller's listing so ordinary
    /// directories cost no extra syscalls.
    static func isFlutterSDKCheckout(
        _ directory: URL,
        contents: ProjectDirectoryContents,
        fileManager: FileManager
    ) -> Bool {
        let names = contents.fileNames
        guard names.contains("bin"),
              names.contains("engine") || names.contains("dev"),
              names.contains("packages") || names.contains("dartdoc_options.yaml") else { return false }
        let binFlutter = directory.appending(path: "bin/flutter")
        guard fileManager.fileExists(atPath: binFlutter.path) else { return false }
        let frameworkLibrary = directory.appending(path: "packages/flutter/lib", directoryHint: .isDirectory)
        let engineStamp = directory.appending(path: "bin/internal/engine.version")
        return fileManager.fileExists(atPath: frameworkLibrary.path)
            || fileManager.fileExists(atPath: engineStamp.path)
    }

    private static func isLibraryDataDirectory(_ directory: URL) -> Bool {
        let name = directory.lastPathComponent
        let parent = directory.deletingLastPathComponent()
        if parent.lastPathComponent == "Library" {
            return libraryDataDirectoryNames.contains(name)
        }
        return name == "CoreSimulator"
            && parent.lastPathComponent == "Developer"
            && parent.deletingLastPathComponent().lastPathComponent == "Library"
    }

    private static func isToolchainCacheDirectory(_ directory: URL) -> Bool {
        let components = directory.pathComponents
        guard components.count >= 3 else { return false }
        let suffix = Array(components.suffix(3))
        if suffix == ["go", "pkg", "mod"] { return true }
        if suffix == ["Library", "pnpm", "store"] { return true }
        if suffix == ["Library", "Android", "sdk"] { return true }
        if Array(components.suffix(2)) == ["Android", "Sdk"] { return true }
        return false
    }
}
