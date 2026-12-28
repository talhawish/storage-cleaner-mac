import Foundation

/// Runs a Quick Clean scan: resolves the items of every enabled `CleanupOption` — fixed cache
/// paths, inactive projects' build output, Docker's reclaimable data, unavailable simulators —
/// and groups them into a `QuickCleanScan`. Pure data-in / data-out so it can be unit-tested
/// without SwiftUI.
struct QuickCleanScanner: Sendable {
    /// Which options a scan looks at.
    enum Scope: Sendable {
        /// Only the options that are on in Settings.
        case enabledOptions
        /// Every option. The ones that are off come back with `isEnabled == false`.
        case everything
    }

    struct Progress: Equatable, Sendable {
        var completedCategories = 0
        var totalCategories = 0
        /// Space found so far.
        var foundBytes: Int64 = 0

        var fraction: Double {
            guard totalCategories > 0 else { return 0 }
            return min(1, Double(completedCategories) / Double(totalCategories))
        }

        var isIndeterminate: Bool { totalCategories == 0 }
    }

    private let options: [CleanupOption]
    private let enabledIDs: Set<String>
    private let collector: FileSystemCollector
    private let permissionHandler: (any StoragePermissionHandling)?
    private let sources: QuickCleanSources

    init(
        options: [CleanupOption] = CleanupOptionsRegistry.allOptions,
        enabledIDs: Set<String>? = nil,
        scope: Scope = .enabledOptions,
        collector: FileSystemCollector = FileSystemCollector(),
        permissionHandler: (any StoragePermissionHandling)? = nil,
        sources: QuickCleanSources = .none
    ) {
        let enabled = enabledIDs ?? QuickCleanPreferences().enabledOptionIDs
        self.enabledIDs = enabled
        self.options = scope == .everything ? options : options.filter { enabled.contains($0.id) }
        self.collector = collector
        self.permissionHandler = permissionHandler
        self.sources = sources
    }

    /// Resolves every option in scope concurrently. `progress` fires as each option completes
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
        progress: (@Sendable (Progress) async -> Void)? = nil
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
        progress: (@Sendable (Progress) async -> Void)?
    ) async -> QuickCleanScan {
        let total = options.count
        // Both project options read the same Home-folder walk; start it once, only if needed.
        let projectArtifacts = needsProjects ? Task { await discoverProjectArtifacts() } : nil
        let buildOutput = needsBuildOutput ? Task { await sources.buildOutput() } : nil
        let devices = needsDevices ? Task { await sources.emulators() } : nil
        let shared = SharedInventories(projectArtifacts: projectArtifacts, buildOutput: buildOutput, devices: devices)
        defer { shared.cancel() }

        let categories = await withTaskGroup(of: (Int, [QuickCleanItem]).self) { group in
            for (index, option) in options.enumerated() {
                group.addTask { (index, await items(for: option, shared: shared)) }
            }
            var itemsByIndex: [Int: [QuickCleanItem]] = [:]
            var categories: [QuickCleanCategory] = []
            for await (index, items) in group {
                itemsByIndex[index] = items
                categories = makeCategories(from: itemsByIndex)
                await progress?(Progress(
                    completedCategories: itemsByIndex.count,
                    totalCategories: total,
                    foundBytes: categories.reduce(0) { $0 + $1.bytes }
                ))
            }
            return categories
        }
        return QuickCleanScan(
            categories: markingItemsInUse(categories),
            projectsInUse: await buildOutput?.value.inUseCheckouts ?? []
        )
    }

    private func makeCategories(from itemsByIndex: [Int: [QuickCleanItem]]) -> [QuickCleanCategory] {
        QuickCleanOverlapFilter.removingNestedItems(from: options.enumerated().compactMap { index, option in
            itemsByIndex[index].map { items in
                QuickCleanCategory(
                    id: option.id,
                    name: option.name,
                    summary: option.description,
                    icon: option.icon,
                    tint: option.resolvedTint,
                    domain: option.domain,
                    safety: option.safety,
                    // Biggest first, so the most impactful items lead the review list.
                    items: items.sorted { $0.bytes > $1.bytes },
                    isEnabled: enabledIDs.contains(option.id)
                )
            }
        })
    }

    private func markingItemsInUse(_ categories: [QuickCleanCategory]) -> [QuickCleanCategory] {
        let holders = sources.openFileHolders(categories.flatMap(\.items).compactMap(\.url))
        guard !holders.isEmpty else { return categories }
        return categories.map { category in
            category.replacingItems(category.items.map { item in
                var item = item
                item.inUseBy = item.url.flatMap { holders[$0] }
                return item
            })
        }
    }

    /// Inventories that more than one option reads, each gathered once.
    private struct SharedInventories: Sendable {
        let projectArtifacts: Task<QuickCleanSourceItems.ProjectArtifacts, Never>?
        let buildOutput: Task<ProjectBuildOutputDiscovery.Inventory, Never>?
        let devices: Task<[EmulatorImage], Never>?

        func cancel() {
            projectArtifacts?.cancel()
            buildOutput?.cancel()
            devices?.cancel()
        }

        /// Items made from a shared inventory; cancelling the scan cancels the work behind it.
        static func items<Value: Sendable>(
            from task: Task<Value, Never>?,
            _ makeItems: (Value) -> [QuickCleanItem]
        ) async -> [QuickCleanItem] {
            guard let task else { return [] }
            return makeItems(await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            })
        }
    }

    // MARK: - Per-option resolution

    private var needsProjects: Bool {
        options.contains { option in
            if case .inactiveProjects = option.source { return true }
            return false
        }
    }

    private var needsBuildOutput: Bool {
        options.contains { option in
            if case .projectBuildOutput = option.source { return true }
            return false
        }
    }

    private var needsDevices: Bool {
        options.contains { $0.source == .unavailableSimulators || $0.source == .simulatorsAndEmulators }
    }

    private func items(for option: CleanupOption, shared: SharedInventories) async -> [QuickCleanItem] {
        guard !Task.isCancelled else { return [] }
        let fixedPaths = option.paths.map { URL(fileURLWithPath: UserHomeDirectory.expandingTilde(in: $0)) }

        switch option.source {
        case .paths:
            return existingItems(at: fixedPaths.flatMap(Self.expandingSharedCache))
        case .aiModelStores:
            return existingItems(at: AIModelStoreDiscovery.paths(in: fixedPaths))
        case .androidStudio:
            return existingItems(at: fixedPaths + sources.androidStudioPaths())
        case let .inactiveProjects(group):
            return await SharedInventories.items(from: shared.projectArtifacts) { $0.items(for: group) }
        case let .projectBuildOutput(group):
            return await SharedInventories.items(from: shared.buildOutput) {
                QuickCleanSourceItems.buildOutputItems(in: $0, for: group)
            }
        case .docker:
            return QuickCleanSourceItems.dockerItems(in: await sources.docker())
        case .unavailableSimulators:
            return await SharedInventories.items(from: shared.devices, QuickCleanSourceItems.unavailableSimulatorItems)
        case .simulatorsAndEmulators:
            return await SharedInventories.items(from: shared.devices, QuickCleanSourceItems.deviceItems)
        }
    }

    /// Caches with one folder per project or tool version. Listing those folders shows what the
    /// space belongs to, and lets one that's in use be kept without keeping all of them.
    private static let sharedCachePaths = Set([
        DependencyPaths.Apple.derivedData,
        DependencyPaths.home(".gradle/caches"),
        DependencyPaths.home(".gradle/wrapper/dists"),
        DependencyPaths.home(".npm")
    ].map(\.normalizedFilesystemPath))

    private static func expandingSharedCache(_ url: URL) -> [URL] {
        guard sharedCachePaths.contains(url.normalizedFilesystemPath),
              let contents = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil
              ) else { return [url] }
        return contents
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
    /// and an exact duplicate stays in the earliest category. A device keeps its place beside its
    /// own quick-boot snapshots, which are safe to clear alone, but doesn't count their bytes again.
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
        let filtered = categories.enumerated().map { index, category in
            category.replacingItems(category.items.filter { item in
                guard let url = item.url else { return true }
                let path = url.normalizedFilesystemPath
                return kept.contains(KeptPath(categoryIndex: index, path: path)) && emitted.insert(path).inserted
            })
        }
        let files = filtered.flatMap(\.items).filter { $0.url != nil }
        return filtered.map { category in
            category.replacingItems(category.items.map { subtractingListedFiles(files, from: $0) })
        }
    }

    private static func subtractingListedFiles(_ files: [QuickCleanItem], from item: QuickCleanItem) -> QuickCleanItem {
        guard let folder = item.target.action?.device?.trashDirectoryURL else { return item }
        let listed = files.reduce(Int64(0)) { total, file in
            file.url.map(folder.isAncestor(of:)) == true ? total + file.bytes : total
        }
        return listed > 0 ? item.withBytes(max(0, item.bytes - listed)) : item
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
