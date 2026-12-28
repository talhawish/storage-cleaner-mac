import Foundation

/// Option definitions. Paths come from `DependencyPaths` / `DeveloperToolCaches` wherever a
/// scanner uses the same locations, so the dashboard, Quick Clean, and the cleanup policy can
/// never drift apart.
extension CleanupOptionsRegistry {
    // MARK: - Developer tools

    static let developerToolOptions: [CleanupOption] = appleOptions + languageOptions + [
        CleanupOption(
            id: "homebrew-cache",
            name: "Homebrew Cache",
            description: "Downloaded formula bottles and cask installers; installed packages stay",
            icon: "wineglass.fill",
            iconColor: "yellow",
            domain: .cliTooling,
            safety: .safe,
            paths: ["~/Library/Caches/Homebrew"],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .junkFiles
        ),
        CleanupOption(
            id: "dev-tool-caches",
            name: "Tool & Editor Caches",
            description: "Playwright, Cypress, CocoaPods, Carthage, Go build, Turborepo, ccache, JetBrains, "
                + "and VS Code / Cursor caches",
            icon: "wrench.and.screwdriver.fill",
            iconColor: "teal",
            domain: .otherCaches,
            safety: .safe,
            paths: DependencyPaths.tildePaths(DeveloperToolCaches.paths),
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .developerToolCaches
        ),
        CleanupOption(
            id: "docker-reclaimable",
            name: "Docker Build Cache & Dangling Images",
            description: "Builder cache and untagged image layers, removed through Docker. "
                + "Running containers, tagged images, and volumes are never touched",
            icon: "shippingbox.fill",
            iconColor: "cyan",
            domain: .containers,
            safety: .safe,
            paths: [],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .dockerArtifacts,
            source: .docker
        )
    ]

    private static let appleOptions: [CleanupOption] = [
        CleanupOption(
            id: "xcode-derived",
            name: "Xcode DerivedData & Caches",
            description: "Build intermediates, index data, SwiftUI preview simulators, and documentation caches",
            icon: "hammer.fill",
            iconColor: "blue",
            domain: .appleDevelopment,
            safety: .safe,
            paths: DependencyPaths.tildePaths(
                [DependencyPaths.Apple.derivedData] + DependencyPaths.Apple.regenerableCaches
            ),
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .xcodeArtifacts
        ),
        CleanupOption(
            id: "xcode-archives",
            name: "Xcode Archives",
            description: "Xcode archive bundles (.xcarchive), including the dSYMs needed to "
                + "symbolicate crashes from shipped builds",
            icon: "archivebox.fill",
            iconColor: "blue",
            domain: .appleDevelopment,
            safety: .review,
            paths: ["~/Library/Developer/Xcode/Archives"],
            isSafeByDefault: false,
            category: .developerTools,
            storageKind: .xcodeArtifacts
        ),
        CleanupOption(
            id: "swiftpm-checkouts",
            name: "SwiftPM Checkouts",
            description: "Swift Package Manager downloaded source checkouts",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "orange",
            domain: .appleDevelopment,
            safety: .safe,
            paths: ["~/Library/Caches/org.swift.swiftpm"],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .xcodeArtifacts
        )
    ]

    private static let languageOptions: [CleanupOption] = [
        CleanupOption(
            languageCache: "node-modules",
            name: "npm, pnpm, Yarn & Bun Caches",
            description: "Package download caches; projects re-download what they need on the next install",
            icon: "globe",
            iconColor: "green",
            domain: .webDevelopment,
            paths: [
                "~/.npm", "~/Library/pnpm/store", "~/Library/Caches/pnpm", "~/.local/share/pnpm/store",
                "~/.pnpm-store", "~/.cache/yarn", "~/.yarn/berry/cache", "~/.yarn/berry/metadata",
                "~/.bun/install/cache"
            ],
            storageKind: .nodeDependencies
        ),
        CleanupOption(
            languageCache: "gradle-cache",
            name: "Gradle, Kotlin & JVM Caches",
            description: "Gradle caches, wrapper distributions and daemon logs, Kotlin/Native downloads, "
                + "and the Ivy cache",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "indigo",
            domain: .mobileDevelopment,
            paths: DependencyPaths.Gradle.cacheDirStrings.filter { !$0.hasSuffix("/.m2/repository") },
            storageKind: .gradleDependencies
        ),
        CleanupOption(
            id: "maven-repository",
            name: "Maven Local Repository",
            description: "Downloaded Maven dependencies, plus anything you `mvn install`-ed locally",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "indigo",
            domain: .mobileDevelopment,
            safety: .review,
            paths: ["~/.m2/repository"],
            isSafeByDefault: false,
            category: .developerTools,
            storageKind: .gradleDependencies
        ),
        CleanupOption(
            languageCache: "flutter-cache",
            name: "Flutter & Dart Cache",
            description: "Flutter tool cache and downloaded pub packages; global activations stay",
            icon: "wind",
            iconColor: "cyan",
            domain: .mobileDevelopment,
            paths: ["~/.pub-cache/hosted", "~/.pub-cache/git", "~/Library/Caches/flutter"],
            storageKind: .flutterArtifacts
        ),
        CleanupOption(
            languageCache: "cargo-cache",
            name: "Cargo Cache",
            description: "Rust crate registry and git checkouts; installed binaries and toolchains stay",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "orange",
            domain: .otherCaches,
            paths: DependencyPaths.tildePaths(DependencyPaths.Rust.cacheDirs),
            storageKind: .rustDependencies
        ),
        CleanupOption(
            languageCache: "pip-cache",
            name: "Python Cache",
            description: "pip, Poetry, Pipenv, uv, and Hatch download caches; virtual environments stay",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "yellow",
            domain: .otherCaches,
            paths: DependencyPaths.tildePaths(DependencyPaths.Python.downloadCaches),
            storageKind: .pythonDependencies
        ),
        CleanupOption(
            languageCache: "composer-cache",
            name: "Composer Cache",
            description: "PHP Composer downloaded packages and cache",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "purple",
            domain: .otherCaches,
            paths: DependencyPaths.tildePaths(DependencyPaths.PHP.cacheDirs),
            storageKind: .phpDependencies
        ),
        CleanupOption(
            languageCache: "ruby-cache",
            name: "Ruby Cache",
            description: "Downloaded gems and Bundler's index cache; installed gems and Ruby versions stay",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "red",
            domain: .otherCaches,
            paths: DependencyPaths.tildePaths(DependencyPaths.Ruby.downloadCaches),
            storageKind: .rubyDependencies
        ),
        CleanupOption(
            languageCache: "nuget-cache",
            name: ".NET NuGet Cache",
            description: "NuGet global packages and HTTP caches; restored by the next `dotnet restore`",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "purple",
            domain: .otherCaches,
            paths: DependencyPaths.tildePaths(DependencyPaths.DotNet.downloadCaches),
            storageKind: .dotnetDependencies
        ),
        CleanupOption(
            languageCache: "go-cache",
            name: "Go Module Cache",
            description: "Go downloaded modules and packages",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "cyan",
            domain: .otherCaches,
            paths: DependencyPaths.tildePaths(DependencyPaths.Golang.cacheDirs),
            storageKind: .goDependencies
        )
    ]

    // MARK: - Projects

    static let projectOptions: [CleanupOption] = [
        CleanupOption(
            id: "project-build-artifacts",
            name: "Inactive Project Dependencies & Builds",
            description: "node_modules, Rust target, Gradle build, Pods, .build, .dart_tool, vendor, and similar "
                + "folders in projects untouched for your inactivity threshold. Source code is never touched",
            icon: "shippingbox.and.arrow.backward.fill",
            iconColor: "indigo",
            domain: .otherCaches,
            safety: .safe,
            paths: [],
            isSafeByDefault: true,
            category: .projects,
            storageKind: .junkFiles,
            source: .inactiveProjects(.regenerable)
        ),
        CleanupOption(
            id: "project-environments",
            name: "Inactive Project Environments & Outputs",
            description: "Python virtual environments, dist folders, and unpinned vendor trees in inactive "
                + "projects. Moved to the Trash, since a rebuild may not match exactly",
            icon: "folder.badge.minus",
            iconColor: "orange",
            domain: .otherCaches,
            safety: .review,
            paths: [],
            isSafeByDefault: false,
            category: .projects,
            storageKind: .junkFiles,
            source: .inactiveProjects(.restorable)
        ),
        CleanupOption(
            id: "active-project-builds",
            name: "All Project Builds & Dependencies",
            description: "Build output and installed dependencies in every project and git worktree, including "
                + "ones you're working on. The next build or install takes longer. Projects used in the last "
                + "two hours are skipped",
            icon: "hammer.circle.fill",
            iconColor: "orange",
            domain: .otherCaches,
            safety: .review,
            paths: [],
            isSafeByDefault: false,
            category: .projects,
            storageKind: .junkFiles,
            source: .projectBuildOutput(.regenerable)
        ),
        CleanupOption(
            id: "project-release-bundles",
            name: "Release Bundles in Build Folders",
            description: "Exported .xcarchive, .ipa, and .aab files. An archive holds the dSYMs that symbolicate "
                + "crashes from that release. Moved to the Trash",
            icon: "shippingbox.circle.fill",
            iconColor: "violet",
            domain: .otherCaches,
            safety: .review,
            paths: [],
            isSafeByDefault: false,
            category: .projects,
            storageKind: .junkFiles,
            source: .projectBuildOutput(.releaseBundles)
        )
    ]

    // MARK: - Caches

    static let cacheOptions: [CleanupOption] = [
        CleanupOption(
            id: "browser-cache",
            name: "Browser Caches",
            description: "Safari, Chrome, Edge, Firefox, Arc, Brave, and Chromium caches",
            icon: "safari.fill",
            iconColor: "teal",
            domain: .browserData,
            safety: .safe,
            paths: DependencyPaths.Browser.cacheDirStrings,
            isSafeByDefault: true,
            category: .caches,
            storageKind: .browserCaches
        ),
        CleanupOption(
            id: "system-logs",
            name: "System Logs",
            description: "Crash reports and diagnostic logs",
            icon: "doc.text.fill",
            iconColor: "orange",
            domain: .otherCaches,
            safety: .review,
            paths: ["~/Library/Logs/DiagnosticReports", "~/Library/Logs/CrashReporter"],
            isSafeByDefault: false,
            category: .caches,
            storageKind: .junkFiles
        ),
        CleanupOption(
            id: "ai-model-cache",
            name: "AI Model Cache",
            description: "Ollama, HuggingFace, LM Studio downloaded models",
            icon: "sparkles",
            iconColor: "violet",
            domain: .artificialIntelligence,
            safety: .review,
            paths: DependencyPaths.tildePaths(DependencyPaths.ArtificialIntelligence.cacheDirs),
            isSafeByDefault: false,
            category: .caches,
            storageKind: .aiModelCaches,
            source: .aiModelStores
        )
    ]

    // MARK: - System

    static let systemOptions: [CleanupOption] = [
        CleanupOption(
            id: "trash",
            name: "Trash",
            description: "Files already in Trash still occupying disk space",
            icon: "trash.fill",
            iconColor: "gray",
            domain: .trash,
            safety: .review,
            paths: ["~/.Trash"],
            isSafeByDefault: false,
            category: .system,
            storageKind: .trash
        ),
        CleanupOption(
            id: "tmp-files",
            name: "Temporary Files",
            description: "Stale crash handler caches and diagnostic temporary files",
            icon: "doc.badge.clock.fill",
            iconColor: "orange",
            domain: .otherCaches,
            safety: .safe,
            paths: [
                "~/Library/Caches/crashpad_handler",
                "~/Library/Caches/chrome_crashpad_handler",
                "~/Library/Caches/com.crashlytics.data"
            ],
            isSafeByDefault: true,
            category: .system,
            storageKind: .junkFiles
        )
    ]

    // MARK: - Emulators

    static let emulatorOptions: [CleanupOption] = [
        CleanupOption(
            id: "ios-device-support",
            name: "iOS Device Support",
            description: "Debug-symbol packs for symbolication when attaching a real iOS device",
            icon: "ladybug.fill",
            iconColor: "violet",
            domain: .appleDevelopment,
            safety: .safe,
            paths: DependencyPaths.tildePaths(DependencyPaths.Apple.deviceSupportRoots),
            isSafeByDefault: true,
            category: .emulators,
            storageKind: .iosDeviceSupport
        ),
        CleanupOption(
            id: "unavailable-simulators",
            name: "Unavailable Simulators",
            description: "Simulator devices whose iOS, watchOS, tvOS, or visionOS runtime is no longer "
                + "installed. They can't boot; deleted with simctl",
            icon: "iphone.slash",
            iconColor: "blue",
            domain: .appleDevelopment,
            safety: .safe,
            paths: [],
            isSafeByDefault: true,
            category: .emulators,
            storageKind: .xcodeArtifacts,
            source: .unavailableSimulators
        ),
        CleanupOption(
            id: "simulators-emulators",
            name: "Simulators & Emulators",
            description: "iPhone, iPad, and Android devices that aren't running, with the apps and data on them",
            icon: "apps.iphone",
            iconColor: "indigo",
            domain: .mobileDevelopment,
            safety: .review,
            paths: [],
            isSafeByDefault: false,
            category: .emulators,
            storageKind: .xcodeArtifacts,
            source: .simulatorsAndEmulators
        ),
        CleanupOption(
            id: "android-studio-caches",
            name: "Android Studio & Emulator Caches",
            description: "Android Studio's versioned IDE caches and the quick-boot snapshots of emulators "
                + "that aren't running; the next boot is a cold boot",
            icon: "smartphone",
            iconColor: "mint",
            domain: .mobileDevelopment,
            safety: .safe,
            paths: [],
            isSafeByDefault: true,
            category: .emulators,
            storageKind: .androidStudioArtifacts,
            source: .androidStudio
        )
    ]
}

private extension CleanupOption {
    /// A package-manager download cache: always safe, on by default, in Developer Tools.
    init(
        languageCache id: String,
        name: String,
        description: String,
        icon: String,
        iconColor: String,
        domain: StorageDomain,
        paths: [String],
        storageKind: StorageFindingKind
    ) {
        self.init(
            id: id,
            name: name,
            description: description,
            icon: icon,
            iconColor: iconColor,
            domain: domain,
            safety: .safe,
            paths: paths,
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: storageKind
        )
    }
}
