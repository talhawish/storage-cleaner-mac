import SwiftUI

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

    enum Category: String, CaseIterable, Sendable {
        case developerTools = "Developer Tools"
        case caches = "Caches"
        case system = "System"
        case emulators = "Emulators"
    }
}

enum CleanupOptionsRegistry {
    static let allOptions: [CleanupOption] = [
        // Developer Tools
        CleanupOption(
            id: "xcode-derived",
            name: "Xcode DerivedData & Caches",
            description: "Build intermediates, index data, SwiftUI preview simulators, and documentation caches",
            icon: "hammer.fill",
            iconColor: "blue",
            domain: .appleDevelopment,
            safety: .safe,
            paths: ["~/Library/Developer/Xcode/DerivedData"] + DependencyPaths.Apple.regenerableCaches.map(\.path),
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
        ),
        CleanupOption(
            id: "node-modules",
            name: "npm, pnpm, Yarn & Bun Caches",
            description: "Package download caches; projects re-download what they need on the next install",
            icon: "globe",
            iconColor: "green",
            domain: .webDevelopment,
            safety: .safe,
            paths: [
                "~/.npm",
                "~/Library/pnpm/store",
                "~/Library/Caches/pnpm",
                "~/.local/share/pnpm/store",
                "~/.pnpm-store",
                "~/.cache/yarn",
                "~/.yarn/berry/cache",
                "~/.yarn/berry/metadata",
                "~/.bun/install/cache"
            ],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .nodeDependencies
        ),
        CleanupOption(
            id: "gradle-cache",
            name: "Gradle Caches",
            description: "Gradle build caches and downloaded wrapper distributions",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "indigo",
            domain: .mobileDevelopment,
            safety: .safe,
            paths: DependencyPaths.Gradle.cacheDirStrings.filter { !$0.hasSuffix("/.m2/repository") },
            isSafeByDefault: true,
            category: .developerTools,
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
            id: "flutter-cache",
            name: "Flutter Cache",
            description: "Flutter tool cache and downloaded pub packages",
            icon: "wind",
            iconColor: "cyan",
            domain: .mobileDevelopment,
            safety: .safe,
            paths: ["~/.pub-cache/hosted", "~/.pub-cache/git", "~/Library/Caches/flutter"],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .flutterArtifacts
        ),
        CleanupOption(
            id: "cargo-cache",
            name: "Cargo Cache",
            description: "Rust package registry and build artifacts",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "orange",
            domain: .otherCaches,
            safety: .safe,
            paths: ["~/.cargo/registry", "~/.cargo/git/db", "~/.cargo/git/checkouts"],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .rustDependencies
        ),
        CleanupOption(
            id: "pip-cache",
            name: "Python Cache",
            description: "pip, Poetry, conda, uv, and virtual environment caches",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "yellow",
            domain: .otherCaches,
            safety: .safe,
            paths: [
                "~/Library/Caches/pip",
                "~/Library/Caches/pypoetry",
                "~/Library/Caches/uv",
                "~/.cache/pip",
                "~/.cache/uv"
            ],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .pythonDependencies
        ),
        CleanupOption(
            id: "composer-cache",
            name: "Composer Cache",
            description: "PHP Composer downloaded packages and cache",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "purple",
            domain: .otherCaches,
            safety: .safe,
            paths: [
                "~/Library/Caches/composer",
                "~/.composer/cache"
            ],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .phpDependencies
        ),
        CleanupOption(
            id: "ruby-cache",
            name: "Ruby Cache",
            description: "RubyGems cache, Bundler packages, and version manager data",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "red",
            domain: .otherCaches,
            safety: .safe,
            paths: [
                "~/Library/Caches/gems",
                "~/.gem/cache"
            ],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .rubyDependencies
        ),
        CleanupOption(
            id: "nuget-cache",
            name: ".NET NuGet Cache",
            description: "NuGet downloaded packages and HTTP cache",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "purple",
            domain: .otherCaches,
            safety: .safe,
            paths: [
                "~/.nuget/packages",
                "~/Library/Caches/NuGet"
            ],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .dotnetDependencies
        ),
        CleanupOption(
            id: "go-cache",
            name: "Go Module Cache",
            description: "Go downloaded modules and packages",
            icon: "chevron.left.forwardslash.chevron.right",
            iconColor: "cyan",
            domain: .otherCaches,
            safety: .safe,
            paths: ["~/go/pkg/mod"],
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .goDependencies
        ),
        CleanupOption(
            id: "homebrew-cache",
            name: "Homebrew Cache",
            description: "Homebrew downloaded formulae and cask packages",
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
            description: "Playwright, Firebase, CocoaPods, Go build, JetBrains, and editor / dev app caches",
            icon: "wrench.and.screwdriver.fill",
            iconColor: "teal",
            domain: .otherCaches,
            safety: .safe,
            paths: DeveloperToolCaches.paths.map(\.path),
            isSafeByDefault: true,
            category: .developerTools,
            storageKind: .developerToolCaches
        ),

        // Caches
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
            paths: [
                "~/Library/Logs/DiagnosticReports",
                "~/Library/Logs/CrashReporter"
            ],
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
            paths: DependencyPaths.ArtificialIntelligence.cacheDirs.map(\.path),
            isSafeByDefault: false,
            category: .caches,
            storageKind: .aiModelCaches
        ),

        // System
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
        ),

        // Emulators
        CleanupOption(
            id: "ios-device-support",
            name: "iOS Device Support",
            description: "Debug-symbol packs for symbolication when attaching a real iOS device",
            icon: "ladybug.fill",
            iconColor: "violet",
            domain: .appleDevelopment,
            safety: .safe,
            paths: [
                "~/Library/Developer/Xcode/iOS DeviceSupport",
                "~/Library/Developer/Xcode/tvOS DeviceSupport",
                "~/Library/Developer/Xcode/watchOS DeviceSupport",
                "~/Library/Developer/Xcode/visionOS DeviceSupport"
            ],
            isSafeByDefault: true,
            category: .emulators,
            storageKind: .iosDeviceSupport
        )
    ]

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

    /// Resolves the canonical `StorageFindingKind` for `url` by finding the
    /// first registered `CleanupOption` whose `paths` entry is a parent of
    /// (or equal to) the URL. Used to attribute Quick Clean cleanups — and
    /// any URL-based delete that runs without a matching dashboard finding
    /// — to the correct audit kind. Returns `nil` when no option claims the
    /// path; callers decide whether to fall back to `.junkFiles` or skip.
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
        return nil
    }
}

extension CleanupOption {
    var resolvedTint: Color {
        let domainColor = AppTheme.color(for: domain)
        guard domainColor == .secondary else { return domainColor }
        return Self.tintPalette[iconColor, default: .secondary]
    }

    private static let tintPalette: [String: Color] = [
        "blue": AppTheme.accent, "cyan": AppTheme.cyan, "mint": AppTheme.mint,
        "orange": AppTheme.orange, "pink": AppTheme.pink, "rose": AppTheme.rose,
        "indigo": AppTheme.indigo, "teal": AppTheme.teal, "violet": AppTheme.violet,
        "yellow": .yellow, "red": .red, "green": .green, "purple": AppTheme.violet,
        "gray": .gray
    ]
}
