import Foundation

enum DependencyPaths {
    private static let home = UserHomeDirectory.url

    static func home(_ path: String) -> URL {
        home.appendingPathComponent(path)
    }

    // MARK: - Node.js / Bun

    enum Node {
        static let cacheDirs: [URL] = [
            home(".npm"),
            home("Library/pnpm/store"),
            home("Library/Caches/pnpm"),
            home(".local/share/pnpm/store"),
            home(".pnpm-store"),
            home(".yarn"),
            home(".cache/yarn"),
            home(".bun/install/cache"),
            home(".bun/install/global")
        ]
    }

    // MARK: - Python

    enum Python {
        static let cacheDirs: [URL] = [
            home("Library/Caches/pip"),
            home("Library/Caches/pypoetry"),
            home("Library/Caches/conda"),
            home("Library/Caches/pipenv"),
            home("Library/Caches/uv"),
            home(".cache/pip"),
            home(".cache/uv"),
            home(".pyenv/versions"),
            home(".local/share/virtualenvs")
        ]

        /// Download caches only. Poetry keeps project virtualenvs inside its cache folder, so
        /// only its package `cache` and wheel `artifacts` are listed — environments stay.
        static let downloadCaches: [URL] = [
            home("Library/Caches/pip"),
            home("Library/Caches/pypoetry/cache"),
            home("Library/Caches/pypoetry/artifacts"),
            home("Library/Caches/pipenv"),
            home("Library/Caches/uv"),
            home("Library/Caches/hatch"),
            home(".cache/pip"),
            home(".cache/uv")
        ]
    }

    // MARK: - Rust

    enum Rust {
        static let cacheDirs: [URL] = [
            home(".cargo/registry"),
            home(".cargo/git/db"),
            home(".cargo/git/checkouts")
        ]
    }

    // MARK: - Go

    enum Golang {
        static let cacheDirs: [URL] = [
            home("go/pkg/mod")
        ]
    }

    // MARK: - PHP (Composer)

    enum PHP {
        static let cacheDirs: [URL] = [
            home("Library/Caches/composer"),
            home(".composer/cache")
        ]
        static let projectVendorMaxDepth = Projects.maxDepth + 1
    }

    // MARK: - Ruby

    enum Ruby {
        static let cacheDirs: [URL] = downloadCaches + [
            home(".rbenv/versions"),
            home(".rvm/gems"),
            home(".rvm/rubies")
        ]

        /// Downloaded gem packages and Bundler's index cache; installed gems stay.
        static let downloadCaches: [URL] = [
            home("Library/Caches/gems"),
            home(".gem/cache"),
            home(".gem/specs"),
            home(".bundle/cache")
        ]
    }

    // MARK: - .NET (NuGet)

    enum DotNet {
        static let cacheDirs: [URL] = downloadCaches + [home(".dotnet/tools")]

        /// NuGet's global packages folder and its HTTP / plugin caches; restored on the next
        /// `dotnet restore`.
        static let downloadCaches: [URL] = [
            home(".nuget/packages"),
            home("Library/Caches/NuGet"),
            home(".local/share/NuGet/v3-cache"),
            home(".local/share/NuGet/http-cache"),
            home(".local/share/NuGet/plugins-cache")
        ]
    }

    // MARK: - Gradle / Maven

    enum Gradle {
        static var cacheDirs: [URL] {
            let environment = ProcessInfo.processInfo.environment
            let customGradleHome = environment["GRADLE_USER_HOME"].flatMap { path -> URL? in
                guard path.hasPrefix("/"), !path.isEmpty else { return nil }
                return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            }
            let gradleHomes = [customGradleHome, home(".gradle")].compactMap { $0 }
            var seen = Set<String>()
            let uniqueGradleHomes = gradleHomes.filter { seen.insert($0.standardizedFileURL.path).inserted }
            let gradleCaches = uniqueGradleHomes.flatMap { gradleHome in
                [
                    gradleHome.appending(path: "caches", directoryHint: .isDirectory),
                    gradleHome.appending(path: "wrapper/dists", directoryHint: .isDirectory),
                    // Daemon registries and logs; a new daemon recreates them.
                    gradleHome.appending(path: "daemon", directoryHint: .isDirectory)
                ]
            }
            return gradleCaches + jvmToolCaches + [home(".m2/repository")]
        }

        /// Kotlin/Native toolchain downloads and the Ivy cache used by sbt and Ant; every build
        /// re-downloads what it needs.
        static let jvmToolCaches: [URL] = [
            home(".konan/cache"),
            home(".konan/dependencies"),
            home(".ivy2/cache")
        ]

        /// Tilde-prefixed equivalents for cleanup options, keeping the scan and cleanup roots in sync.
        static var cacheDirStrings: [String] {
            DependencyPaths.tildePaths(cacheDirs)
        }
    }

    // MARK: - CLI Tools

    enum CLI {
        static let homeDirs: [URL] = [
            home(".rustup"),
            home(".volta"),
            home(".nvm"),
            home(".fnm"),
            home("Library/Caches/Homebrew"),
            home(".cargo/bin"),
            home(".pyenv"),
            home(".rbenv"),
            home(".rvm"),
            home(".bun/bin")
        ]

        static let systemDirs: [URL] = [
            URL(fileURLWithPath: "/opt/homebrew/Cellar", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/Caskroom", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/var", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/Cellar", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/Caskroom", isDirectory: true)
        ]
    }

    // MARK: - Apple Development

    enum Apple {
        static let derivedData = home("Library/Developer/Xcode/DerivedData")
        static let archives = home("Library/Developer/Xcode/Archives")
        static let coreSimulator = home("Library/Developer/CoreSimulator")
        static let swiftPM = home("Library/Caches/org.swift.swiftpm")
        /// Rebuilt by Xcode on demand: SwiftUI preview simulators, Playground devices, the
        /// documentation cache, and CoreSimulator's dyld/shared caches.
        static let regenerableCaches: [URL] = [
            home("Library/Developer/Xcode/UserData/Previews"),
            home("Library/Developer/XCPGDevices"),
            home("Library/Developer/Xcode/DocumentationCache"),
            home("Library/Developer/CoreSimulator/Caches"),
            home("Library/Caches/com.apple.dt.Xcode"),
            home("Library/Caches/com.apple.amp.itmstransporter"),
            home("Library/Logs/CoreSimulator")
        ]
        /// Debug-symbol packs used to symbolicate stack traces when attaching a real device. These
        /// are re-downloaded automatically by Xcode on demand, so the per-version folders are safe
        /// to remove when you no longer need to symbolicate against them.
        static let iosDeviceSupport = home("Library/Developer/Xcode/iOS DeviceSupport")
        static let tvosDeviceSupport = home("Library/Developer/Xcode/tvOS DeviceSupport")
        static let watchOSDeviceSupport = home("Library/Developer/Xcode/watchOS DeviceSupport")
        static let visionOSDeviceSupport = home("Library/Developer/Xcode/visionOS DeviceSupport")
        /// All Device Support roots. The `Simulator` and runtime paths live in `coreSimulator` and
        /// are surfaced through `EmulatorManagementService`, not here.
        static let deviceSupportRoots: [URL] = [
            iosDeviceSupport,
            tvosDeviceSupport,
            watchOSDeviceSupport,
            visionOSDeviceSupport
        ]
    }

    // MARK: - Docker / Containers

    enum Docker {
        static let cacheDirs: [URL] = [
            home("Library/Containers/com.docker.docker"),
            home(".docker"),
            home(".colima"),
            home("Library/Application Support/OrbStack")
        ]
    }

    // MARK: - Flutter

    enum Flutter {
        static let cacheDirs: [URL] = [
            home(".pub-cache"),
            home("Library/Caches/flutter"),
            home("Developer/flutter")
        ]
    }

    // MARK: - React Native

    /// Bare React Native only — Expo-specific paths (`.expo`, Expo Go caches) are
    /// intentionally omitted. Project-local build artifacts are discovered by
    /// walking `Projects.searchRoots` and are not listed here.
    enum ReactNative {
        static let projectDependencyMaxDepth = Projects.maxDepth + 1

        /// Subpaths of a React Native project root that hold per-project build artifacts.
        /// All are matched by name via `ProjectTechnology.reactNative.dependencyDirectoryNames`
        /// so `ProjectHibernationService` can remove them with the same machinery used for
        /// other technologies.
        static let buildSubpaths: [String] = [
            "ios/Pods",
            "ios/build",
            "android/app/build",
            "android/.gradle",
            "android/build"
        ]
    }

    // MARK: - Android

    enum Android {
        static var cacheDirs: [URL] {
            [
                home("Library/Android/sdk"),
                home(".android/avd")
            ] + studioCacheDirs(in: home("Library/Caches/Google"))
        }

        /// Android Studio writes versioned cache folders (`AndroidStudio2024.3`, `AndroidStudio2025.1`, …)
        /// inside `~/Library/Caches/Google`. Discover them dynamically and fall back to the base name.
        static func studioCacheDirs(in googleCachesRoot: URL, fileManager: FileManager = .default) -> [URL] {
            let discovered = AndroidStudioCacheDiscovery.studioCacheFolders(
                in: googleCachesRoot,
                fileManager: fileManager
            )
            return discovered.isEmpty
                ? [googleCachesRoot.appending(path: "AndroidStudio", directoryHint: .isDirectory)]
                : discovered
        }
    }

    // MARK: - AI Models

    enum ArtificialIntelligence {
        static let huggingFaceHub = home(".cache/huggingface/hub")
        static let cacheDirs: [URL] = [
            home(".ollama/models"),
            huggingFaceHub,
            home(".lmstudio/models"),
            home(".cache/lm-studio/models"),
            home("stable-diffusion-webui/models")
        ]
    }

    // MARK: - General Home Storage Inventory

    /// Locations already owned by focused scanners, plus broad user locations
    /// covered by the media/project scanners. The generic folder inventory uses
    /// this list to avoid presenting the same bytes a second time. Unknown sibling
    /// directories remain eligible without requiring a vendor-specific entry.
    enum StorageInventory {
        /// These trees have dedicated storage scanners. Prune them from model
        /// discovery too: bundled dependency weights are not independent downloads.
        static var ownedStorageRoots: [URL] {
            [DependencyPaths.Apple.derivedData, DependencyPaths.Apple.archives,
             DependencyPaths.Apple.coreSimulator, DependencyPaths.Apple.swiftPM]
                + DependencyPaths.Apple.deviceSupportRoots
                + DependencyPaths.Node.cacheDirs
                + DependencyPaths.Python.cacheDirs
                + DependencyPaths.Rust.cacheDirs
                + DependencyPaths.Golang.cacheDirs
                + DependencyPaths.PHP.cacheDirs
                + DependencyPaths.Ruby.cacheDirs
                + DependencyPaths.DotNet.cacheDirs
                + DependencyPaths.Gradle.cacheDirs
                + DependencyPaths.CLI.homeDirs
                + DependencyPaths.Docker.cacheDirs
                + DependencyPaths.Flutter.cacheDirs
                + DependencyPaths.Android.cacheDirs
                + DependencyPaths.ArtificialIntelligence.cacheDirs
                + DependencyPaths.Browser.cacheDirs
                + DependencyPaths.Apple.regenerableCaches
                + DeveloperToolCaches.paths
                + RuntimeVersionCatalog.homeStorageRoots(home: home)
        }

        /// Other apps' containers are left out because cleanup never touches them, and macOS
        /// interrupts the scan with a permission prompt for each one it opens.
        static var excludedModelRoots: [URL] {
            ownedStorageRoots + [home(".Trash"), home("Applications"), DependencyPaths.SystemJunk.caches]
                + SystemJunkProtectionPolicy.protectedRoots
        }

        static var excludedFolderRoots: [URL] {
            let paths = ownedStorageRoots + [
                home("Desktop"), home("Downloads"), home("Documents"), home("Movies"),
                home("Pictures"), home("Music"), home("Public"), home("Applications"), home(".Trash"),
                DependencyPaths.SystemJunk.applicationSupport,
                DependencyPaths.SystemJunk.caches,
                DependencyPaths.SystemJunk.containers,
                DependencyPaths.SystemJunk.groupContainers,
                DependencyPaths.SystemJunk.preferences,
                DependencyPaths.SystemJunk.savedApplicationState,
                DependencyPaths.SystemJunk.diagnosticReports,
                DependencyPaths.SystemJunk.crashReporter
            ] + DependencyPaths.Projects.searchRoots

            var seen = Set<String>()
            return paths
                .map(\.standardizedFileURL)
                .filter { seen.insert($0.path).inserted }
        }
    }

    // MARK: - Browser Caches

    enum Browser {
        static let cacheDirs: [URL] = [
            home("Library/Caches/com.apple.Safari"),
            home("Library/Caches/Google/Chrome"),
            home("Library/Caches/Google/Chrome-headless"),
            home("Library/Caches/Microsoft Edge"),
            home("Library/Caches/Firefox"),
            home("Library/Caches/company.thebrowser.Browser"),
            home("Library/Caches/BraveSoftware"),
            home("Library/Caches/Chromium")
        ]

        /// `cacheDirs` re-expressed as `~`-prefixed strings, suitable for
        /// `CleanupOption.paths` (which `QuickCleanScanner` tilde-expands at
        /// scan time). This is the single source of truth for browser cache
        /// locations: the dashboard scanner consumes `cacheDirs`, the Quick
        /// Clean registry consumes `cacheDirStrings`, and both stay in lockstep
        /// by construction.
        static let cacheDirStrings: [String] = DependencyPaths.tildePaths(cacheDirs)
    }

    // MARK: - Media Roots

    enum Media {
        /// Raster image formats whose pixel data `NSImage` (and QuickLook) can decode
        /// without any extra plumbing. Used by thumbnail and preview code paths.
        static let imageExtensions: Set<String> = [
            "png", "jpg", "jpeg", "gif", "bmp", "tiff", "tif",
            "webp", "heic", "heif", "raw", "dng"
        ]
        /// Vector formats that require a separate renderer (WKWebView) because
        /// `NSImage(contentsOf:)` only handles them on macOS 14+ and even then can
        /// produce inconsistently-sized bitmaps.
        static let vectorImageExtensions: Set<String> = [
            "svg"
        ]
        /// Combined set used by the screenshot scanner and other file-pattern scanners
        /// that should accept both raster and vector images.
        static let allImageExtensions: Set<String> = imageExtensions.union(vectorImageExtensions)
        static let videoExtensions: Set<String> = [
            "mov", "mp4", "m4v", "avi", "mkv", "webm"
        ]
    }

    // MARK: - Document & Archive Roots

    /// File types surfaced by duplicate-document detection: office documents, spreadsheets,
    /// presentations, markup files, e-books, and the common compressed-archive formats.
    /// SVG is intentionally excluded — it lives under `Media.vectorImageExtensions` so it gets
    /// a real preview and thumbnail in the media views.
    enum Documents {
        static let documentExtensions: Set<String> = [
            // Documents
            "pdf", "doc", "docx", "rtf", "rtfd", "pages", "odt", "epub", "txt", "md",
            // Spreadsheets
            "csv", "tsv", "xls", "xlsx", "numbers", "ods",
            // Presentations
            "ppt", "pptx", "key", "odp",
            // Markup
            "html", "htm", "xml", "json", "yaml", "yml",
            // Compressed archives
            "zip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "7z", "rar"
        ]
    }

    // MARK: - Leftover Installers

    /// Loose installer and package files that linger after an app is installed. Scanned regardless of
    /// size, so even small leftover packages surface (unlike the 100 MB Large Files threshold).
    enum Leftovers {
        static var searchRoots: [URL] {
            ScanPreferences.includingExternalVolumes([
                home("Downloads"),
                home("Desktop"),
                home("Documents")
            ])
        }

        /// Installer and package extensions treated as leftovers. Android packages (`apk`/`aab`) are
        /// intentionally excluded — they have their own `androidPackages` scanner — so the Leftovers
        /// section surfaces both kinds without ever double-counting the same file.
        static let installerExtensions: Set<String> = [
            "dmg", "pkg", "mpkg", "iso", "xip", "msi", "exe",
            "ipa", "ipsw", "deb", "rpm"
        ]

        static let androidPackageExtensions: Set<String> = [
            "apk", "aab"
        ]

        /// Package-like file types that should still surface in Large Files if they cross the
        /// threshold, even when the executable bit is set by a build or download tool.
        static let largeFilePackageExtensions = installerExtensions.union(androidPackageExtensions)

        /// Path components that mark build outputs or dependency caches. Matches inside these are
        /// skipped so a project's own generated installers are never flagged as leftovers.
        static let blockedPathComponents: Set<String> = [
            ".build", ".git", ".gradle", ".swiftpm", "DerivedData",
            "Pods", "build", "node_modules", "vendor", "Library", "Applications"
        ]
    }

    // MARK: - Developer Project Roots

    /// Conventional project roots used by developer storage category scanners.
    /// Project Activity uses the broader `activitySearchRoots` collection.
    enum Projects {
        /// Project Activity walks the whole accessible Home folder so projects
        /// in custom and hidden locations aren't limited to conventional roots.
        /// External volumes are included only when the user enables that setting.
        static var activitySearchRoots: [URL] {
            ScanPreferences.includingExternalVolumes([home])
        }

        /// Project Activity has no arbitrary depth or size cutoff. Its traversal
        /// policy prunes generated dependency trees instead.
        static let activityMaxDepth = Int.max
        static let activityMinimumProjectSize: Int64 = 0

        static var searchRoots: [URL] {
            ScanPreferences.includingExternalVolumes([
                home("Developer"),
                home("Documents"),
                home("Desktop"),
                home("Projects"),
                home("Code"),
                home("Work"),
                home("dev"),
                home("src"),
                home("repos"),
                home("git"),
                home("workspace"),
                home("Sites"),
                home("development"),
                home("IdeaProjects"),
                home("AndroidStudioProjects"),
                home("StudioProjects"),
                home("Documents/GitHub")
            ])
        }

        /// How deep to descend into each search root before giving up on finding
        /// a project marker. Descent stops as soon as a project is detected.
        static let maxDepth = 6

        /// Tiny marker-only folders are common inside SDKs, templates, package
        /// fixtures, and framework repos. Project Activity is storage-focused,
        /// so only surface projects large enough to be meaningful in the UI.
        static let minimumProjectSize: Int64 = 1_048_576
    }

    // MARK: - System Junk

    /// Re-export of `SystemJunkPaths` so callers that already use `DependencyPaths.SystemJunk.…`
    /// continue to compile without changes. The actual data lives in `SystemJunkPaths.swift` to
    /// keep this enum under the 350-line type-body cap.
    enum SystemJunk {
        static let applicationSupport = SystemJunkPaths.applicationSupport
        static let caches = SystemJunkPaths.caches
        static let containers = SystemJunkPaths.containers
        static let groupContainers = SystemJunkPaths.groupContainers
        static let preferences = SystemJunkPaths.preferences
        static let savedApplicationState = SystemJunkPaths.savedApplicationState
        static let diagnosticReports = SystemJunkPaths.diagnosticReports
        static let crashReporter = SystemJunkPaths.crashReporter
    }
}

extension DependencyPaths {
    /// `urls` as `~`-prefixed strings for `CleanupOption.paths` (which `QuickCleanScanner`
    /// tilde-expands at scan time), so scanners and Quick Clean share one list of locations.
    static func tildePaths(_ urls: [URL]) -> [String] {
        let homePath = UserHomeDirectory.path
        return urls.map { url in
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(homePath + "/") else { return path }
            return "~/" + String(path.dropFirst(homePath.count + 1))
        }
    }
}
