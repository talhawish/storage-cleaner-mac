import Foundation

/// Looks inside a build folder before it is deleted. `build` and `.dart_tool` belong to the build
/// tool, but people and scripts put their own files there too: exported App Store archives (with
/// the only copy of a release's dSYMs), store screenshots, generated audio. A rebuild brings back
/// none of those, so only the contents a build tool is known to write are offered for deletion.
///
/// Like `RegenerableContentPolicy`, this is an allowlist: an entry it does not recognize is kept.
enum BuildOutputInspector {
    /// What a build folder splits into.
    struct Contents: Equatable, Sendable {
        /// Tool output, as the fewest folders that cover it. The folder itself when all of it is.
        let removable: [URL]
        /// Shipped builds found inside the output: `.xcarchive`, `.ipa`, and `.aab`.
        let releaseBundles: [URL]
        /// Entries no build tool is known to write.
        let unrecognized: [URL]

        var isFullyRemovable: Bool { releaseBundles.isEmpty && unrecognized.isEmpty }
    }

    /// Splits `folder` into removable output and what has to stay.
    static func inspect(_ folder: URL, fileManager: FileManager = .default) -> Contents {
        let unrecognized = needsChildCheck(folder)
            ? children(of: folder, fileManager: fileManager).filter { !isToolOutput($0, fileManager: fileManager) }
            : []
        let bundles = releaseBundles(in: folder, excluding: unrecognized, fileManager: fileManager)
        let kept = Set((unrecognized + bundles).map(\.standardizedFileURL.path))
        return Contents(
            removable: kept.isEmpty ? [folder] : covering(folder, excluding: kept, fileManager: fileManager),
            releaseBundles: bundles,
            unrecognized: unrecognized
        )
    }

    /// `true` for an `.xcarchive`, `.ipa`, or `.aab`.
    static func isReleaseBundle(_ url: URL) -> Bool {
        releaseBundleExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: - Structure

    /// An Xcode DerivedData folder under any name (`-derivedDataPath build/dd`): Xcode's own
    /// intermediates folder inside `Build` appears nowhere else.
    static func isDerivedData(_ folder: URL, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: folder.appending(path: "Build/Intermediates.noindex").path)
    }

    /// A SwiftPM clone folder under any name (`-clonedSourcePackagesDirPath .spm`).
    static func isSwiftPackageClones(_ folder: URL, fileManager: FileManager = .default) -> Bool {
        ["workspace-state.json", "checkouts", "repositories"].allSatisfy {
            fileManager.fileExists(atPath: folder.appending(path: $0).path)
        }
    }

    // MARK: - Recognized output

    private static let releaseBundleExtensions: Set<String> = ["xcarchive", "ipa", "aab"]

    /// Folders whose top level mixes tool output with whatever else was put there. Dependency
    /// trees such as `node_modules` are written by their package manager alone.
    private static func needsChildCheck(_ folder: URL) -> Bool {
        ["build", ".dart_tool"].contains(folder.lastPathComponent)
    }

    private static let toolOutputNames: Set<String> = [
        // Flutter's `build`
        "app", "ios", "macos", "web", "linux", "windows", "test_cache", "unit_test_assets",
        "native_assets", "native_hooks", "flutter_assets", "integration_test",
        // Gradle's `build`
        "intermediates", "outputs", "generated", "tmp", "kotlin", "reports", "libs", "classes",
        "resources", "test-results", "kotlin-classes", "android-profile",
        // Xcode's build products and DerivedData
        "Build", "Logs", "Index.noindex", "ModuleCache.noindex", "CompilationCache.noindex",
        "SDKStatCaches.noindex", "SymbolCache.noindex", "SDKExplicitPrecompiledModules",
        "SourcePackages", "XCBuildData", "TextIndex", "info.plist",
        // Dart's `.dart_tool`
        "flutter_build", "hooks_runner", "flutterfire", "package_config.json",
        "package_config_subset", "package_graph.json", "version", "dartpad", "pub", "build",
        "build_resolvers", "extension_discovery",
        ".DS_Store"
    ]

    private static let xcodeConfigurationPrefixes = ["Debug", "Release", "Profile"]

    /// Folders Gradle writes into every module's output. A Flutter app has one output folder per
    /// plugin, named after the plugin, so those are recognized by content.
    private static let gradleModuleMarkers = ["intermediates", "generated", "outputs", "tmp", "kotlin"]

    private static func isToolOutput(_ url: URL, fileManager: FileManager) -> Bool {
        let name = url.lastPathComponent
        if toolOutputNames.contains(name)
            || name.hasSuffix(".cache.dill.track.dill")
            || url.pathExtension == "build"
            || isFlutterBuildHash(name)
            || xcodeConfigurationPrefixes.contains(where: name.hasPrefix) {
            return true
        }
        return gradleModuleMarkers.contains {
            fileManager.fileExists(atPath: url.appending(path: $0).path)
        }
    }

    /// Flutter names incremental build stores after an MD5 digest.
    private static func isFlutterBuildHash(_ name: String) -> Bool {
        name.count == 32 && name.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    // MARK: - Traversal

    /// Large tool-only folders that never hold a shipped build. Gradle's intermediates do contain
    /// an `.aab`, but only as an input to the real one in `outputs`.
    private static let bundleSearchPruned: Set<String> = [
        "intermediates", "Intermediates.noindex", "SourcePackages", "Index.noindex",
        "ModuleCache.noindex", "CompilationCache.noindex", "SDKStatCaches.noindex",
        "node_modules", "test_cache", "flutter_build", "hooks_runner", ".git"
    ]

    private static func releaseBundles(
        in folder: URL,
        excluding excluded: [URL],
        fileManager: FileManager
    ) -> [URL] {
        guard folder.lastPathComponent != "node_modules",
              let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        let excludedPaths = Set(excluded.map(\.standardizedFileURL.path))
        var bundles: [URL] = []
        while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
            if isReleaseBundle(url) {
                bundles.append(url)
                enumerator.skipDescendants()
            } else if bundleSearchPruned.contains(url.lastPathComponent)
                || excludedPaths.contains(url.standardizedFileURL.path) {
                enumerator.skipDescendants()
            }
        }
        return bundles.sorted { $0.path < $1.path }
    }

    /// The fewest entries under `folder` that cover everything except `kept`.
    private static func covering(_ folder: URL, excluding kept: Set<String>, fileManager: FileManager) -> [URL] {
        children(of: folder, fileManager: fileManager).flatMap { child -> [URL] in
            let path = child.standardizedFileURL.path
            if kept.contains(path) { return [] }
            guard kept.contains(where: { $0.hasPrefix(path + "/") }) else { return [child] }
            return covering(child, excluding: kept, fileManager: fileManager)
        }
    }

    private static func children(of folder: URL, fileManager: FileManager) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return contents.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
