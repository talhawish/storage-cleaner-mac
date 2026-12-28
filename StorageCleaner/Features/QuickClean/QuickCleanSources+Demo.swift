import Foundation

extension QuickCleanSources {
    /// Made-up projects and devices for UI tests and demo launches, which never walk the
    /// developer's real projects, Docker, or simulators. Covers every state the review list shows:
    /// a build to delete, one in use, a project left alone, and devices of both kinds.
    static let demo: QuickCleanSources = {
        let projects = DependencyPaths.home("Developer")
        let busyFolder = projects.appending(path: "demo-shop/node_modules")
        var sources = QuickCleanSources.none
        sources.emulators = { demoDevices }
        sources.buildOutput = {
            .init(
                regenerable: [
                    .init(
                        url: projects.appending(path: "demo-app/build"),
                        bytes: 2_400_000_000,
                        title: "demo-app/build"
                    ),
                    .init(url: busyFolder, bytes: 800_000_000, title: "demo-shop/node_modules")
                ],
                inUseCheckouts: [projects.appending(path: "demo-game")]
            )
        }
        sources.openFileHolders = { $0.contains(busyFolder) ? [busyFolder: "node"] : [:] }
        return sources
    }()

    private static let demoDevices: [EmulatorImage] = {
        let folder = URL(filePath: "/tmp/StorageCleanerDemo/Pixel_9.avd")
        return [
            device("demo-iphone", .simulatorDevices, "iPhone 17 Pro", "27.0", .simctlDevice(udid: "demo-iphone")),
            device(
                folder.path,
                .androidVirtualDevice,
                "Pixel 9",
                "API 36",
                .androidVirtualDevice(folder: folder, descriptor: nil)
            )
        ]
    }()

    private static func device(
        _ id: String,
        _ platform: EmulatorPlatform,
        _ title: String,
        _ version: String,
        _ removal: EmulatorRemoval
    ) -> EmulatorImage {
        EmulatorImage(
            id: id,
            platform: platform,
            title: title,
            versionLabel: version,
            key: VersionKey.parse(version),
            bytes: 6_000_000_000,
            detail: "",
            removal: removal,
            isRemovable: true,
            lastUsed: nil
        )
    }
}
