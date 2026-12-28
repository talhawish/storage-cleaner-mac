import Foundation

/// Caches written by developer tools and code editors that are not package managers: test-runner
/// browsers, build caches, IDE caches, and editor (Electron) caches. Every entry is rebuilt
/// automatically by its tool, so `RegenerableContentPolicy` deletes them immediately.
///
/// Data-driven like `RuntimeVersionCatalog`: support a new tool by adding an entry, not code.
/// Anything holding user state (editor settings, workspace history, extensions) stays out.
enum DeveloperToolCaches {
    struct Entry: Sendable {
        let name: String
        let paths: [URL]
    }

    static let entries: [Entry] = toolEntries + editorEntries

    static var paths: [URL] {
        entries.flatMap(\.paths)
    }

    /// Folder names directly under `~/Library/Caches` that belong to a tool (not an app), so
    /// orphaned-app detection never mistakes them for leftovers of an uninstalled app.
    static var libraryCacheDirectoryNames: Set<String> {
        let caches = SystemJunkPaths.caches
        return Set(paths.compactMap { url in
            url.deletingLastPathComponent().matchesFilesystemURL(caches) ? url.lastPathComponent : nil
        })
    }

    private static func home(_ path: String) -> URL {
        DependencyPaths.home(path)
    }

    private static func libraryCaches(_ names: String...) -> [URL] {
        names.map { SystemJunkPaths.caches.appending(path: $0, directoryHint: .isDirectory) }
    }

    private static let toolEntries: [Entry] = [
        Entry(name: "Playwright browsers", paths: libraryCaches("ms-playwright", "ms-playwright-go")),
        Entry(name: "Puppeteer browsers", paths: [home(".cache/puppeteer")]),
        // Only the public spec repos: a private spec repo added with `pod repo add` is not
        // re-created automatically, so it stays.
        Entry(
            name: "CocoaPods",
            paths: libraryCaches("CocoaPods") + [home(".cocoapods/repos/trunk"), home(".cocoapods/repos/master")]
        ),
        Entry(name: "Carthage", paths: libraryCaches("org.carthage.CarthageKit")),
        Entry(name: "Go build cache", paths: libraryCaches("go-build")),
        Entry(name: "golangci-lint", paths: libraryCaches("golangci-lint")),
        Entry(name: "Turborepo", paths: libraryCaches("turbo")),
        Entry(name: "Cypress binaries", paths: libraryCaches("Cypress")),
        Entry(name: "Selenium drivers", paths: [home(".cache/selenium")]),
        Entry(name: "ccache & sccache", paths: libraryCaches("ccache", "Mozilla.sccache")),
        Entry(name: "Zig", paths: [home(".cache/zig")]),
        Entry(name: "Coursier (Scala)", paths: libraryCaches("Coursier")),
        Entry(name: "Hex packages (Elixir)", paths: [home(".hex/packages")]),
        Entry(name: "Dart analysis server", paths: [home(".dartServer/.analysis-driver")]),
        Entry(name: "Yarn (v1) cache", paths: libraryCaches("Yarn")),
        Entry(name: "node-gyp headers", paths: libraryCaches("node-gyp") + [home(".cache/node-gyp")]),
        Entry(name: "TypeScript", paths: libraryCaches("typescript")),
        Entry(name: "Deno", paths: libraryCaches("deno")),
        Entry(name: "Electron downloads", paths: libraryCaches("electron", "electron-builder")),
        Entry(name: "JetBrains IDE caches", paths: libraryCaches("JetBrains")),
        Entry(name: "Bazel", paths: [home(".cache/bazel")]),
        Entry(name: "pre-commit", paths: [home(".cache/pre-commit")]),
        Entry(name: "Prisma engines", paths: [home(".cache/prisma")]),
        Entry(name: "Terraform plugins", paths: [home(".terraform.d/plugin-cache")]),
        Entry(name: "Firebase CLI", paths: [home(".cache/firebase")]),
        Entry(name: "Node & Corepack", paths: [home(".cache/node")]),
        Entry(name: "VS Code ripgrep", paths: [home(".cache/vscode-ripgrep")]),
        Entry(
            name: "Android CLI cache",
            paths: [home(".android/cache"), home(".android/metrics"), home(".android/build-cache")]
        ),
        Entry(name: "SwiftLint", paths: libraryCaches("SwiftLint"))
    ]

    /// Editors and developer apps whose Application Support folder is named after them.
    static let editorNames = [
        "Code", "Code - Insiders", "Cursor", "Windsurf", "VSCodium",
        "Antigravity", "Trae", "Claude", "Postman"
    ]

    /// Electron-based editors and developer apps keep their caches beside user settings in
    /// Application Support; only regenerable cache and log folders are listed, never `User/`,
    /// `Partitions/`, `IndexedDB`, or `Local Storage`.
    private static let editorEntries: [Entry] = {
        let cacheFolders = [
            "Cache", "Cache.noindex", "CachedData", "CachedExtensionVSIXs", "CachedProfilesData",
            "Code Cache", "GPUCache", "DawnGraphiteCache", "GraphiteDawnCache", "DawnWebGPUCache",
            "Crashpad", "logs", "Service Worker/CacheStorage"
        ]
        return editorNames.map { editor in
            let root = SystemJunkPaths.applicationSupport.appending(path: editor, directoryHint: .isDirectory)
            return Entry(
                name: "\(editor) caches",
                paths: cacheFolders.map { root.appending(path: $0, directoryHint: .isDirectory) }
            )
        }
    }()
}
