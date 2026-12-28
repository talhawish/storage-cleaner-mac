import Foundation

/// Finds dependency and build folders in every project on disk, including the ones being worked on.
///
/// `ProjectActivityScanner` answers "which projects are abandoned"; this answers "what could be
/// rebuilt right now". It goes by the folders themselves rather than by a project's technology, so
/// it also reaches git worktrees, monorepo packages, game engines, and custom DerivedData folders.
///
/// Read-only. Two things are never reported:
/// * anything in a checkout touched within `inUseWindow`, or that a running process works in;
/// * any folder git tracks files in, because then it is source, whatever it is called.
struct ProjectBuildOutputDiscovery: Sendable {
    struct Output: Equatable, Sendable {
        let url: URL
        let bytes: Int64
        /// Path from the checkout's parent, e.g. `my-app/android/app/build`.
        let title: String
    }

    struct Inventory: Equatable, Sendable {
        /// Tool output that a rebuild or reinstall recreates.
        var regenerable: [Output] = []
        /// `.xcarchive`, `.ipa`, and `.aab` files inside build folders.
        var releaseBundles: [Output] = []
        /// Checkouts left out because they were in use.
        var inUseCheckouts: [URL] = []
    }

    static let defaultInUseWindow: TimeInterval = 2 * 60 * 60

    private let searchRoots: [URL]
    private let inUseWindow: TimeInterval
    private let now: @Sendable () -> Date
    private let workingDirectories: @Sendable () -> [URL]

    init(
        searchRoots: [URL] = DependencyPaths.Projects.activitySearchRoots,
        inUseWindow: TimeInterval = defaultInUseWindow,
        now: @escaping @Sendable () -> Date = { .now },
        workingDirectories: @escaping @Sendable () -> [URL] = { ProcessWorkingDirectories.current() }
    ) {
        self.searchRoots = searchRoots
        self.inUseWindow = inUseWindow
        self.now = now
        self.workingDirectories = workingDirectories
    }

    func discover(fileManager: FileManager = .default) async -> Inventory {
        let folders = searchRoots.flatMap { buildFolders(in: $0, fileManager: fileManager) }
        let byCheckout = Dictionary(grouping: folders) { Self.checkoutRoot(of: $0, fileManager: fileManager) }
        let occupied = Set(workingDirectories().map {
            Self.checkoutRoot(containing: $0, fileManager: fileManager) ?? $0.standardizedFileURL
        }.map(\.normalizedFilesystemPath))

        // Checkouts are independent and measuring them is mostly waiting on the disk.
        let results = await withTaskGroup(of: (URL, Inventory).self) { group in
            for (checkout, folders) in byCheckout {
                let isOccupied = occupied.contains(checkout.normalizedFilesystemPath)
                group.addTask { (checkout, inventory(of: folders, in: checkout, isOccupied: isOccupied)) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        return results.sorted { $0.0.path < $1.0.path }.reduce(into: Inventory()) { total, result in
            total.regenerable += result.1.regenerable
            total.releaseBundles += result.1.releaseBundles
            total.inUseCheckouts += result.1.inUseCheckouts
        }
    }

    private func inventory(of folders: [URL], in checkout: URL, isOccupied: Bool) -> Inventory {
        let fileManager = FileManager.default
        let inUse = Inventory(inUseCheckouts: [checkout])
        // The cheap signals first: a busy checkout is never measured.
        if isOccupied || isRecent(Self.gitActivity(at: checkout).max()) { return inUse }

        let index = GitTrackedPaths(checkout: checkout, fileManager: fileManager)
        var inventory = Inventory()
        for folder in folders where !index.tracksFiles(in: folder) {
            guard !Task.isCancelled else { return Inventory() }
            let measurement = Self.measure(folder, fileManager: fileManager)
            if isRecent(measurement.newestChange) { return inUse }
            Self.append(folder, measurement, checkout: checkout, to: &inventory, fileManager: fileManager)
        }
        return inventory
    }

    private func isRecent(_ date: Date?) -> Bool {
        date.map { now().timeIntervalSince($0) < inUseWindow } ?? false
    }

    private static func append(
        _ folder: URL,
        _ measurement: Measurement,
        checkout: URL,
        to inventory: inout Inventory,
        fileManager: FileManager
    ) {
        func output(_ url: URL, bytes: Int64? = nil) -> Output? {
            let bytes = bytes ?? FileSystemItemSizer.allocatedSize(of: url, fileManager: fileManager)
            guard bytes > 0 else { return nil }
            return Output(url: url, bytes: bytes, title: title(of: url, in: checkout))
        }
        let contents = BuildOutputInspector.inspect(folder, fileManager: fileManager)
        if contents.isFullyRemovable {
            inventory.regenerable += [output(folder, bytes: measurement.bytes)].compactMap { $0 }
        } else {
            inventory.regenerable += contents.removable.compactMap { output($0) }
            inventory.releaseBundles += contents.releaseBundles.compactMap { output($0) }
        }
    }

    // MARK: - Traversal

    /// Hidden folders that hold checkouts; every other hidden folder belongs to a tool, and the
    /// `node_modules` inside an editor extension is the extension, not a cache.
    private static let hiddenCheckoutParents: Set<String> = [".claude", ".worktrees", ".codex", ".cursor"]

    private func buildFolders(in root: URL, fileManager: FileManager) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ) else { return [] }
        var found: [URL] = []

        while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            let name = url.lastPathComponent
            if ProjectDiscoveryTraversalPolicy.isToolInstallation(url) {
                enumerator.skipDescendants()
            } else if RegenerableContentPolicy.isBuildFolder(url, fileManager: fileManager) {
                found.append(url)
                enumerator.skipDescendants()
            } else if Self.shouldSkip(url, named: name, fileManager: fileManager) {
                enumerator.skipDescendants()
            }
        }
        return found
    }

    private static func shouldSkip(_ url: URL, named name: String, fileManager: FileManager) -> Bool {
        if hiddenCheckoutParents.contains(name) { return false }
        if name.hasPrefix(".") || ProjectDiscoveryTraversalPolicy.shouldSkipHomeSearch(at: url) { return true }
        // Only a folder with a `bin/flutter` can be an SDK checkout; list it just then.
        guard fileManager.fileExists(atPath: url.appending(path: "bin/flutter").path),
              let contents = ProjectDetector.directoryContents(at: url, fileManager: fileManager) else {
            return false
        }
        return ProjectDiscoveryTraversalPolicy.isFlutterSDKCheckout(
            url,
            contents: contents,
            fileManager: fileManager
        )
    }

    // MARK: - Checkouts

    /// The git checkout (or worktree) `folder` belongs to, else the folder's parent.
    private static func checkoutRoot(of folder: URL, fileManager: FileManager) -> URL {
        let parent = folder.standardizedFileURL.deletingLastPathComponent()
        return checkoutRoot(containing: parent, fileManager: fileManager) ?? parent
    }

    /// The nearest folder at or above `directory` with a `.git` entry.
    private static func checkoutRoot(containing directory: URL, fileManager: FileManager) -> URL? {
        var candidate = directory.standardizedFileURL
        while candidate.pathComponents.count > 1 {
            if fileManager.fileExists(atPath: candidate.appending(path: ".git").path) { return candidate }
            candidate = candidate.deletingLastPathComponent()
        }
        return nil
    }

    /// When git last recorded a commit, checkout, or staged change.
    private static func gitActivity(at checkout: URL) -> [Date] {
        guard let gitDirectory = GitTrackedPaths.gitDirectory(of: checkout) else { return [] }
        return ["index", "HEAD", "logs/HEAD"].compactMap { name in
            let url = gitDirectory.appending(path: name)
            return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
    }

    private static func title(of url: URL, in checkout: URL) -> String {
        let root = checkout.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.starts(with: root) else { return url.lastPathComponent }
        return ([checkout.lastPathComponent] + components.dropFirst(root.count)).joined(separator: "/")
    }

    // MARK: - Measuring

    private struct Measurement {
        var bytes: Int64 = 0
        var newestChange: Date?
    }

    /// Size and most recent change in one pass.
    private static func measure(_ folder: URL, fileManager: FileManager) -> Measurement {
        let keys = FileSystemItemSizer.resourceKeys.union([.contentModificationDateKey])
        var measurement = Measurement()
        guard let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else {
            return measurement
        }
        while !Task.isCancelled {
            let hasItem = autoreleasepool {
                guard let url = enumerator.nextObject() as? URL else { return false }
                guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else {
                    return true
                }
                measurement.bytes += FileSystemItemSizer.allocatedSize(from: values)
                if let changed = values.contentModificationDate,
                   changed > (measurement.newestChange ?? .distantPast) {
                    measurement.newestChange = changed
                }
                return true
            }
            guard hasItem else { break }
        }
        return measurement
    }
}

/// Answers "does git track anything in this folder?" from the checkout's index file, without
/// running git (which a sandboxed build cannot).
struct GitTrackedPaths {
    private let checkout: URL
    /// `nil` when there is no index: nothing is tracked.
    private let index: Data?
    /// Version 4 compresses paths against each other, so they can't be searched for.
    private let isSearchable: Bool

    init(checkout: URL, fileManager: FileManager = .default) {
        self.checkout = checkout.standardizedFileURL
        let url = Self.gitDirectory(of: checkout, fileManager: fileManager)?.appending(path: "index")
        index = url.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
        isSearchable = index.map { $0.count > Self.versionOffset && $0[Self.versionOffset] < 4 } ?? true
    }

    /// An index that can't be searched counts as tracking everything.
    func tracksFiles(in folder: URL) -> Bool {
        guard let index else { return false }
        guard isSearchable else { return true }
        let root = checkout.pathComponents
        let components = folder.standardizedFileURL.pathComponents
        guard components.starts(with: root), components.count > root.count else { return false }
        let path = components.dropFirst(root.count).joined(separator: "/")
        return index.range(of: Data((path + "/").utf8)) != nil
    }

    /// `.git` itself, or the folder a worktree's `.git` file points to.
    static func gitDirectory(of checkout: URL, fileManager: FileManager = .default) -> URL? {
        let dotGit = checkout.appending(path: ".git")
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue { return dotGit }
        guard let contents = try? String(contentsOf: dotGit, encoding: .utf8),
              contents.hasPrefix(gitFilePrefix) else { return nil }
        let path = contents.dropFirst(gitFilePrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/")
            ? URL(fileURLWithPath: path, isDirectory: true)
            : checkout.appending(path: path, directoryHint: .isDirectory).standardizedFileURL
    }

    private static let gitFilePrefix = "gitdir: "
    /// Low byte of the big-endian version number after the `DIRC` signature.
    private static let versionOffset = 7
}
