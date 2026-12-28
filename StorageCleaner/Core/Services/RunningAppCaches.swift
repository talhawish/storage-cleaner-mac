import AppKit

/// Which cache folders belong to an app that is open right now.
///
/// The App Sandbox hides other programs' open files, so `OpenFileHolders` finds nothing in the App
/// Store build. The list of open apps is still available there, and an open app is using its own
/// caches. Commands running in a terminal stay invisible; the Quick Clean confirmation says so.
enum RunningAppCaches {
    struct App: Equatable, Sendable {
        let bundleIdentifier: String
        let name: String
    }

    /// An app, or a family of apps, and the folders it works in while open.
    private struct Owner {
        /// Matches this identifier and anything below it (`com.jetbrains` covers every IDE).
        var bundleIdentifier: String?
        var name: String?
        let folders: [URL]

        func matches(_ app: App) -> Bool {
            if let name, app.name == name { return true }
            guard let bundleIdentifier else { return false }
            return app.bundleIdentifier == bundleIdentifier
                || app.bundleIdentifier.hasPrefix(bundleIdentifier + ".")
        }
    }

    /// The name of an open app that owns each of `urls`. Folders nobody is using are absent.
    static func holders(of urls: [URL], runningApps: [App] = runningApps()) -> [URL: String] {
        guard !urls.isEmpty, !runningApps.isEmpty else { return [:] }
        var holders: [URL: String] = [:]
        for owner in owners {
            guard let app = runningApps.first(where: owner.matches) else { continue }
            for url in urls where holders[url] == nil {
                let isOwned = owner.folders.contains {
                    $0.matchesFilesystemURL(url) || $0.isAncestor(of: url) || url.isAncestor(of: $0)
                }
                if isOwned { holders[url] = app.name }
            }
        }
        return holders
    }

    static func runningApps() -> [App] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let identifier = app.bundleIdentifier else { return nil }
            return App(bundleIdentifier: identifier, name: app.localizedName ?? identifier)
        }
    }

    private static var owners: [Owner] {
        developmentApps + browsers + editors
    }

    private static var developmentApps: [Owner] {
        [
            Owner(
                bundleIdentifier: "com.apple.dt.Xcode",
                folders: [DependencyPaths.Apple.derivedData, DependencyPaths.Apple.swiftPM]
                    + DependencyPaths.Apple.regenerableCaches
            ),
            Owner(
                bundleIdentifier: "com.google.android.studio",
                folders: DependencyPaths.Gradle.cacheDirs
                    + DependencyPaths.Android.studioCacheDirs(in: AndroidStudioCacheDiscovery.googleCachesRoot)
            ),
            Owner(
                bundleIdentifier: "com.jetbrains",
                folders: DependencyPaths.Gradle.cacheDirs + [DependencyPaths.home("Library/Caches/JetBrains")]
            )
        ]
    }

    private static var browsers: [Owner] {
        [
            ("com.apple.Safari", "com.apple.Safari"),
            ("com.google.Chrome", "Google/Chrome"),
            ("com.microsoft.edgemac", "Microsoft Edge"),
            ("org.mozilla.firefox", "Firefox"),
            ("company.thebrowser.Browser", "company.thebrowser.Browser"),
            ("com.brave.Browser", "BraveSoftware"),
            ("org.chromium.Chromium", "Chromium")
        ].map { identifier, folder in
            Owner(bundleIdentifier: identifier, folders: [DependencyPaths.home("Library/Caches/\(folder)")])
        }
    }

    /// Electron editors name their Application Support folder after themselves.
    private static var editors: [Owner] {
        DeveloperToolCaches.editorNames.map { name in
            Owner(
                bundleIdentifier: name == "Code" ? "com.microsoft.VSCode" : nil,
                name: name,
                folders: [SystemJunkPaths.applicationSupport.appending(path: name, directoryHint: .isDirectory)]
            )
        }
    }
}
