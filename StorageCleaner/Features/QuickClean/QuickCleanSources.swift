import Foundation

/// The live inventories Quick Clean consults besides fixed cache paths. Injected so the scanner
/// can be tested without walking the real Home folder, Docker, or Xcode.
struct QuickCleanSources: Sendable {
    /// Every project under the Home folder (the same discovery as Project Activity).
    var projects: @Sendable () async -> [ProjectInfo]
    var inactivityThreshold: @Sendable () -> InactivityThreshold
    /// `nil` when Docker isn't installed.
    var docker: @Sendable () async -> DockerSnapshot?
    var emulators: @Sendable () async -> [EmulatorImage]
    /// Android Studio caches and emulator snapshots whose names vary by version and AVD.
    var androidStudioPaths: @Sendable () -> [URL]
    /// Build output of every project that isn't in use, active or not.
    var buildOutput: @Sendable () async -> ProjectBuildOutputDiscovery.Inventory = { .init() }
    /// The program using each folder right now, for the folders that are in use.
    var openFileHolders: @Sendable ([URL]) -> [URL: String] = { _ in [:] }

    /// No dynamic sources: only fixed paths are scanned.
    static let none = QuickCleanSources(
        projects: { [] },
        inactivityThreshold: { .oneMonth },
        docker: { nil },
        emulators: { [] },
        androidStudioPaths: { [] }
    )

    /// Expects to run inside the scanner's Home-folder security scope.
    static func live(docker: DockerService, emulators: any EmulatorsServicing) -> QuickCleanSources {
        QuickCleanSources(
            projects: { await ProjectActivityScanner().scan().projects },
            inactivityThreshold: { InactivityThreshold.current },
            docker: { docker.isInstalled ? await docker.loadSnapshot() : nil },
            emulators: { emulators.measuringRemainingSizes(in: await emulators.discover().filter(\.isDevice)) },
            androidStudioPaths: { AndroidStudioCacheDiscovery.discover() },
            buildOutput: { await ProjectBuildOutputDiscovery().discover() },
            openFileHolders: {
                // The sandbox hides other programs' open files, so go by which apps are open.
                AppSandbox.isActive ? RunningAppCaches.holders(of: $0) : OpenFileHolders.holders(of: $0)
            }
        )
    }
}

// MARK: - Item discovery

/// Turns the live inventories into Quick Clean items. Pure functions of their input, so each rule
/// (which projects count as inactive, which Docker data is safe to prune, which simulators are
/// dead) is unit-tested directly.
enum QuickCleanSourceItems {
    /// Dependency and build folders of every project untouched for `threshold`, split by whether
    /// the project's own tool recreates them exactly.
    struct ProjectArtifacts: Sendable {
        var regenerable: [QuickCleanItem] = []
        var restorable: [QuickCleanItem] = []

        func items(for group: CleanupOption.ProjectArtifactGroup) -> [QuickCleanItem] {
            switch group {
            case .regenerable: regenerable
            case .restorable: restorable
            }
        }
    }

    static func projectArtifacts(
        in projects: [ProjectInfo],
        olderThan threshold: InactivityThreshold,
        fileManager: FileManager = .default
    ) -> ProjectArtifacts {
        var artifacts = ProjectArtifacts()
        for project in projects where project.isHibernatable(olderThan: threshold)
            && !ProjectDiscoveryTraversalPolicy.isToolInstallation(project.path) {
            for directory in ProjectDependencyInventory.directories(for: project, fileManager: fileManager) {
                guard !Task.isCancelled else { return artifacts }
                let isBuildFolder = RegenerableContentPolicy.isBuildFolder(directory, fileManager: fileManager)
                // Archives and hand-made files inside a build folder stay; only the output
                // around them is offered.
                let targets = isBuildFolder
                    ? BuildOutputInspector.inspect(directory, fileManager: fileManager).removable
                    : [directory]
                let items = targets.compactMap { target -> QuickCleanItem? in
                    let bytes = FileSystemItemSizer.allocatedSize(of: target, fileManager: fileManager)
                    guard bytes > 0 else { return nil }
                    return QuickCleanItem(
                        url: target,
                        bytes: bytes,
                        title: projectRelativeTitle(of: target, in: project)
                    )
                }
                if isBuildFolder || RegenerableContentPolicy.isRegenerable(directory, fileManager: fileManager) {
                    artifacts.regenerable += items
                } else {
                    artifacts.restorable += items
                }
            }
        }
        return artifacts
    }

    static func buildOutputItems(
        in inventory: ProjectBuildOutputDiscovery.Inventory,
        for group: CleanupOption.BuildOutputGroup
    ) -> [QuickCleanItem] {
        let outputs = switch group {
        case .regenerable: inventory.regenerable
        case .releaseBundles: inventory.releaseBundles
        }
        return outputs.map { QuickCleanItem(url: $0.url, bytes: $0.bytes, title: $0.title) }
    }

    /// `my-app/android/app/build`: the project name plus the folder's path inside it, so two
    /// projects' `node_modules` are told apart at a glance.
    static func projectRelativeTitle(of directory: URL, in project: ProjectInfo) -> String {
        let root = project.path.standardizedFileURL.pathComponents
        let components = directory.standardizedFileURL.pathComponents
        guard components.starts(with: root), components.count > root.count else {
            return directory.lastPathComponent
        }
        return ([project.name] + components.dropFirst(root.count)).joined(separator: "/")
    }

    /// Build cache and dangling, container-free images. Tagged images, containers, and volumes
    /// may hold work, so they are left to the Docker screen.
    static func dockerItems(in snapshot: DockerSnapshot?) -> [QuickCleanItem] {
        guard let snapshot, snapshot.daemonAvailable else { return [] }
        var items: [QuickCleanItem] = []
        let buildCacheBytes = snapshot.builderCache.reclaimableBytes
        if buildCacheBytes > 0 {
            items.append(actionItem(
                .dockerBuildCache,
                bytes: buildCacheBytes,
                title: "Build cache (\(snapshot.builderCache.entryCount) entries)"
            ))
        }
        let dangling = snapshot.images.filter { image in
            image.repository == "<none>" && (image.tag.isEmpty || image.tag == "<none>")
                && (image.containerCount ?? 0) == 0
        }
        let uniqueIDs = Set(dangling.map(\.id))
        let danglingBytes = dangling
            .reduce(into: [String: Int64]()) { bytes, image in bytes[image.id] = image.uniqueBytes ?? image.bytes }
            .values.reduce(0, +)
        if danglingBytes > 0 {
            items.append(actionItem(
                .dockerDanglingImages,
                bytes: danglingBytes,
                title: "Dangling images (\(uniqueIDs.count))"
            ))
        }
        return items
    }

    /// Simulator devices whose runtime is gone. Booted or locked devices are skipped: simctl
    /// can't delete them.
    static func unavailableSimulatorItems(in images: [EmulatorImage]) -> [QuickCleanItem] {
        images
            .filter { $0.platform == .simulatorDevices && $0.isUnavailable && $0.isRemovable && $0.lockedReason == nil }
            .map(deviceItem)
    }

    /// Simulators and Android virtual devices that work but aren't running. Unavailable ones have
    /// their own, safer category.
    static func deviceItems(in images: [EmulatorImage]) -> [QuickCleanItem] {
        images
            .filter {
                $0.isDevice && !$0.isUnavailable && $0.isRemovable && $0.lockedReason == nil && $0.bytes > 0
            }
            .map(deviceItem)
    }

    private static func deviceItem(_ image: EmulatorImage) -> QuickCleanItem {
        actionItem(.removeDevice(image), bytes: image.bytes, title: "\(image.title) · \(image.versionLabel)")
    }

    private static func actionItem(_ action: QuickCleanAction, bytes: Int64, title: String) -> QuickCleanItem {
        QuickCleanItem(target: .action(action), bytes: bytes, title: title, detail: action.effectDescription)
    }
}
