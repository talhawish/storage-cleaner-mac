import Foundation

/// Runs a Quick Clean scan: resolves the items of every enabled `CleanupOption` — fixed cache
/// paths, inactive projects' build output, Docker's reclaimable data, unavailable simulators —
/// and groups them into a `QuickCleanScan`. Pure data-in / data-out so it can be unit-tested
/// without SwiftUI.
struct QuickCleanScanner: Sendable {
    private let options: [CleanupOption]
    private let collector: FileSystemCollector
    private let permissionHandler: (any StoragePermissionHandling)?
    private let sources: QuickCleanSources

    init(
        options: [CleanupOption] = CleanupOptionsRegistry.allOptions,
        enabledIDs: Set<String>? = nil,
        collector: FileSystemCollector = FileSystemCollector(),
        permissionHandler: (any StoragePermissionHandling)? = nil,
        sources: QuickCleanSources = .none
    ) {
        let enabled = enabledIDs ?? QuickCleanPreferences().enabledOptionIDs
        self.options = options.filter { enabled.contains($0.id) }
        self.collector = collector
        self.permissionHandler = permissionHandler
        self.sources = sources
    }

    /// Resolves every enabled option concurrently. `progress` fires as each option completes
    /// (with the running totals) so the UI can render live status.
    ///
    /// The walk is `Task.isCancelled`-aware; cancellation returns whatever categories have been
    /// collected so far.
    ///
    /// On a sandboxed build the scanner acquires security-scoped access to the home folder before
    /// measuring sizes — `FileManager`'s directory enumerator returns nothing for protected paths
    /// without it, which would surface as `0 KB` for every item. If the user hasn't granted access
    /// the scan returns an empty `QuickCleanScan` with `accessDenied = true` so the view can prompt
    /// for permission instead of misleadingly showing "Nothing to clean". Without a
    /// `permissionHandler` (tests) paths are walked directly.
    func scan(
        progress: (@Sendable (Int, Int) async -> Void)? = nil
    ) async -> QuickCleanScan {
        guard let permissionHandler else {
            return await runScan(progress: progress)
        }
        return await permissionHandler.withHomeFolderAccess { access in
            guard access != nil else {
                return QuickCleanScan(categories: [], accessDenied: true)
            }
            return await runScan(progress: progress)
        }
    }

    private func runScan(
        progress: (@Sendable (Int, Int) async -> Void)?
    ) async -> QuickCleanScan {
        let total = options.count
        // Both project options read the same Home-folder walk; start it once, only if needed.
        let projectArtifacts = needsProjects ? Task { await discoverProjectArtifacts() } : nil
        defer { projectArtifacts?.cancel() }

        let resolved = await withTaskGroup(of: (Int, [QuickCleanItem]).self) { group in
            for (index, option) in options.enumerated() {
                group.addTask {
                    (index, await items(for: option, projectArtifacts: projectArtifacts))
                }
            }
            var itemsByIndex: [Int: [QuickCleanItem]] = [:]
            for await (index, items) in group {
                itemsByIndex[index] = items
                await progress?(itemsByIndex.count, total)
            }
            return itemsByIndex
        }

        let categories = options.enumerated().compactMap { index, option -> QuickCleanCategory? in
            guard let items = resolved[index] else { return nil }
            return QuickCleanCategory(
                id: option.id,
                name: option.name,
                summary: option.description,
                icon: option.icon,
                tint: option.resolvedTint,
                domain: option.domain,
                safety: option.safety,
                // Biggest first, so the most impactful items lead the review list.
                items: items.sorted { $0.bytes > $1.bytes }
            )
        }
        return QuickCleanScan(categories: QuickCleanOverlapFilter.removingNestedItems(from: categories))
    }

    // MARK: - Per-option resolution

    private var needsProjects: Bool {
        options.contains { option in
            if case .inactiveProjects = option.source { return true }
            return false
        }
    }

    private func items(
        for option: CleanupOption,
        projectArtifacts: Task<QuickCleanSourceItems.ProjectArtifacts, Never>?
    ) async -> [QuickCleanItem] {
        guard !Task.isCancelled else { return [] }
        let fixedPaths = option.paths.map { URL(fileURLWithPath: UserHomeDirectory.expandingTilde(in: $0)) }

        switch option.source {
        case .paths:
            return existingItems(at: fixedPaths)
        case .aiModelStores:
            return existingItems(at: AIModelStoreDiscovery.paths(in: fixedPaths))
        case .androidStudio:
            return existingItems(at: fixedPaths + sources.androidStudioPaths())
        case let .inactiveProjects(group):
            guard let projectArtifacts else { return [] }
            let artifacts = await withTaskCancellationHandler {
                await projectArtifacts.value
            } onCancel: {
                projectArtifacts.cancel()
            }
            return artifacts.items(for: group)
        case .docker:
            return QuickCleanSourceItems.dockerItems(in: await sources.docker())
        case .unavailableSimulators:
            return QuickCleanSourceItems.unavailableSimulatorItems(in: await sources.emulators())
        }
    }

    private func discoverProjectArtifacts() async -> QuickCleanSourceItems.ProjectArtifacts {
        let projects = await sources.projects()
        guard !Task.isCancelled else { return QuickCleanSourceItems.ProjectArtifacts() }
        return QuickCleanSourceItems.projectArtifacts(in: projects, olderThan: sources.inactivityThreshold())
    }

    /// Existing, non-empty items at `urls`. Never offers what cleanup is guaranteed to refuse:
    /// essential folders (the Trash folder is the exception — cleaning it removes its contents)
    /// and macOS-protected items such as Safari's cache, which would only turn a one-click clean
    /// into a failure report.
    private func existingItems(at urls: [URL]) -> [QuickCleanItem] {
        let eligible = urls.filter {
            (!CleanupRootGuard.refuses($0) || CleanupMethodResolver.isInTrash($0))
                && !SystemJunkProtectionPolicy.protects($0)
        }
        return collector.collectExistingItems(at: eligible).candidates
            .filter { $0.bytes > 0 }
            .map { QuickCleanItem(url: $0.url, bytes: $0.bytes) }
    }
}

/// Keeps each byte in exactly one Quick Clean item. Options can overlap — a tool cache inside a
/// folder another option lists, or the same folder reached twice — and showing both would count
/// the space twice and fail the second deletion.
enum QuickCleanOverlapFilter {
    /// Drops every file item that equals or lies inside another file item. Ancestors are kept,
    /// and an exact duplicate stays in the earliest category.
    static func removingNestedItems(from categories: [QuickCleanCategory]) -> [QuickCleanCategory] {
        let fileItems = categories.enumerated().flatMap { index, category in
            category.items.compactMap { item in item.url.map { (index, $0.normalizedFilesystemPath) } }
        }
        let ordered = fileItems.sorted { lhs, rhs in
            let lhsDepth = lhs.1.split(separator: "/").count
            let rhsDepth = rhs.1.split(separator: "/").count
            return lhsDepth == rhsDepth ? lhs.0 < rhs.0 : lhsDepth < rhsDepth
        }

        var claimed = Set<String>()
        var kept = Set<KeptPath>()
        for (index, path) in ordered where !isClaimed(path, in: claimed) {
            claimed.insert(path)
            kept.insert(KeptPath(categoryIndex: index, path: path))
        }

        var emitted = Set<String>()
        return categories.enumerated().map { index, category in
            category.replacingItems(category.items.filter { item in
                guard let url = item.url else { return true }
                let path = url.normalizedFilesystemPath
                return kept.contains(KeptPath(categoryIndex: index, path: path)) && emitted.insert(path).inserted
            })
        }
    }

    private struct KeptPath: Hashable {
        let categoryIndex: Int
        let path: String
    }

    private static func isClaimed(_ path: String, in claimed: Set<String>) -> Bool {
        var candidate = path
        while true {
            if claimed.contains(candidate) { return true }
            let parent = (candidate as NSString).deletingLastPathComponent
            guard parent != candidate, !parent.isEmpty else { return false }
            candidate = parent
        }
    }
}
