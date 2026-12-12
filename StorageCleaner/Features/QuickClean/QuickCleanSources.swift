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
            emulators: { await emulators.discover() },
            androidStudioPaths: { AndroidStudioCacheDiscovery.discover() }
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
        for project in projects where project.isHibernatable(olderThan: threshold) {
            for directory in ProjectDependencyInventory.directories(for: project, fileManager: fileManager) {
                guard !Task.isCancelled else { return artifacts }
                let bytes = FileSystemItemSizer.allocatedSize(of: directory, fileManager: fileManager)
                guard bytes > 0 else { continue }
                let item = QuickCleanItem(
                    url: directory,
                    bytes: bytes,
                    title: projectRelativeTitle(of: directory, in: project)
                )
                if RegenerableContentPolicy.isRegenerable(directory, fileManager: fileManager) {
                    artifacts.regenerable.append(item)
                } else {
                    artifacts.restorable.append(item)
                }
            }
        }
        return artifacts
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
            .map { image in
                actionItem(
                    .deleteSimulator(image),
                    bytes: image.bytes,
                    title: "\(image.title) · \(image.versionLabel)"
                )
            }
    }

    private static func actionItem(_ action: QuickCleanAction, bytes: Int64, title: String) -> QuickCleanItem {
        QuickCleanItem(target: .action(action), bytes: bytes, title: title, detail: action.effectDescription)
    }
}
