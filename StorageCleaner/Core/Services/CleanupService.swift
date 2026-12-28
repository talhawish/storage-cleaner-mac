import Foundation

enum CleanupError: Error, LocalizedError {
    case fileNotFound(URL)
    case deletionFailed(URL, Error)
    case containerAuthorizationRequired(URL, Error)
    case protectedSystemItem(URL)
    case essentialLocation(URL)
    case nothingToDelete

    var errorDescription: String? {
        switch self {
        case let .fileNotFound(url):
            "File not found: \(url.lastPathComponent)"
        case let .deletionFailed(url, error):
            "Failed to delete \(url.lastPathComponent): \(error.localizedDescription)"
        case let .containerAuthorizationRequired(url, _):
            "macOS did not authorize access to \(url.lastPathComponent)."
        case let .protectedSystemItem(url):
            "\(url.lastPathComponent) is protected by macOS and was left untouched."
        case let .essentialLocation(url):
            "\(url.path) is an essential folder and is never removed. Select the items inside it instead."
        case .nothingToDelete:
            "No files selected for deletion"
        }
    }
}

/// One successfully removed item, tracked by its *original* location so callers can reconcile
/// findings and audit records. `CleanupResult.deletedURLs` instead holds the resulting Trash
/// locations, which are no longer the paths the app scanned.
struct DeletedItem: Sendable, Equatable {
    let originalURL: URL
    let bytesReclaimed: Int64
    let method: CleanupMethod

    init(originalURL: URL, bytesReclaimed: Int64, method: CleanupMethod = .moveToTrash) {
        self.originalURL = originalURL
        self.bytesReclaimed = bytesReclaimed
        self.method = method
    }
}

struct CleanupResult: Sendable {
    let deletedURLs: [URL]
    let deletedItems: [DeletedItem]
    let failedURLs: [(URL, Error)]
    let totalBytesReclaimed: Int64

    var succeeded: Bool { failedURLs.isEmpty }
    var deletedCount: Int { deletedItems.count }
    var failedCount: Int { failedURLs.count }

    /// Bytes removed with `method`. Only `.deletePermanently` bytes are free on disk right away;
    /// trashed bytes stay allocated until the Trash is emptied.
    func bytesReclaimed(using method: CleanupMethod) -> Int64 {
        deletedItems.reduce(0) { $1.method == method ? $0 + $1.bytesReclaimed : $0 }
    }

    func deletedCount(using method: CleanupMethod) -> Int {
        deletedItems.reduce(0) { $1.method == method ? $0 + 1 : $0 }
    }

    static let empty = CleanupResult(deletedURLs: [], deletedItems: [], failedURLs: [], totalBytesReclaimed: 0)
}

struct CleanupProgress: Sendable, Equatable {
    enum Phase: Sendable, Equatable {
        case preparing
        case movingToTrash
        case permanentlyDeleting
    }

    let phase: Phase
    let completedCount: Int
    let totalCount: Int

    var message: String {
        switch phase {
        case .preparing:
            "Preparing \(completedCount) of \(totalCount)…"
        case .movingToTrash:
            "Moving \(completedCount) of \(totalCount) to Trash…"
        case .permanentlyDeleting:
            "Deleting \(completedCount) of \(totalCount)…"
        }
    }
}

typealias CleanupProgressHandler = @Sendable (CleanupProgress) -> Void

struct CleanupProgressReporter: Sendable {
    private let handler: CleanupProgressHandler

    init(_ handler: @escaping CleanupProgressHandler) {
        self.handler = handler
    }

    func report(_ progress: CleanupProgress) {
        handler(progress)
    }
}

protocol CleanupService: Sendable {
    func delete(urls: [URL]) async -> CleanupResult
    func delete(urls: [URL], precomputedBytes: [URL: Int64]) async -> CleanupResult
    func delete(
        urls: [URL],
        precomputedBytes: [URL: Int64],
        progress: @escaping CleanupProgressHandler
    ) async -> CleanupResult
    /// The same service, deleting for good what it would otherwise move to the Trash. Only for a
    /// cleanup whose confirmation said so.
    var skippingTrash: any CleanupService { get }
}

extension CleanupService {
    var skippingTrash: any CleanupService { self }

    /// Most test and feature-specific cleanup services only need the URL list. The live file
    /// manager service also accepts scan-time byte measurements so deleting a large directory
    /// does not walk the same tree a second time.
    func delete(urls: [URL], precomputedBytes: [URL: Int64]) async -> CleanupResult {
        await delete(urls: urls)
    }

    func delete(
        urls: [URL],
        precomputedBytes: [URL: Int64],
        progress: @escaping CleanupProgressHandler
    ) async -> CleanupResult {
        progress(CleanupProgress(phase: .preparing, completedCount: urls.count, totalCount: urls.count))
        let result = await delete(urls: urls, precomputedBytes: precomputedBytes)
        progress(CleanupProgress(
            phase: .movingToTrash,
            completedCount: result.deletedCount + result.failedCount,
            totalCount: urls.count
        ))
        return result
    }
}

/// Removes cleanup items using the method `CleanupMethodResolver` assigns each one: regenerable
/// content is deleted immediately so its space is actually freed, everything else is moved to
/// Trash so it stays restorable.
struct FileManagerCleanupService: CleanupService {
    private let trashMover: any TrashMoving
    private let methodResolver: CleanupMethodResolver

    init(
        trashMover: any TrashMoving = WorkspaceTrashMover(),
        methodResolver: CleanupMethodResolver = .live
    ) {
        self.trashMover = trashMover
        self.methodResolver = methodResolver
    }

    var skippingTrash: any CleanupService {
        FileManagerCleanupService(trashMover: trashMover, methodResolver: .skippingTrash)
    }

    func delete(urls: [URL]) async -> CleanupResult {
        await delete(urls: urls, precomputedBytes: [:])
    }

    func delete(urls: [URL], precomputedBytes: [URL: Int64]) async -> CleanupResult {
        await delete(urls: urls, precomputedBytes: precomputedBytes, progress: { _ in })
    }

    func delete(
        urls: [URL],
        precomputedBytes: [URL: Int64],
        progress: @escaping CleanupProgressHandler
    ) async -> CleanupResult {
        let deletionURLs = Self.normalizedDeletionURLs(Self.expandingTrashRoots(urls))
        guard !deletionURLs.isEmpty else { return .empty }

        progress(CleanupProgress(phase: .preparing, completedCount: 0, totalCount: deletionURLs.count))
        let normalizedBytes = Dictionary(
            precomputedBytes.map { ($0.key.standardizedFileURL, $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        let prepared = await Self.prepare(
            deletionURLs,
            precomputedBytes: normalizedBytes,
            methodResolver: methodResolver,
            progress: progress
        )
        let toDelete = prepared.items.filter { $0.method == .deletePermanently }
        let toRecycle = prepared.items.filter { $0.method == .moveToTrash }
        let permanentResult = await Self.removePermanently(toDelete, progress: progress)
        let recycleResult = await recycle(toRecycle, progress: progress)

        let deletedItems = permanentResult.deletedItems + recycleResult.deletedItems
        return CleanupResult(
            deletedURLs: permanentResult.deletedURLs + recycleResult.deletedURLs,
            deletedItems: deletedItems,
            failedURLs: prepared.failures + permanentResult.failedURLs + recycleResult.failedURLs,
            totalBytesReclaimed: deletedItems.reduce(0) { $0 + $1.bytesReclaimed }
        )
    }

    private func recycle(
        _ items: [PreparedDeletion],
        progress: @escaping CleanupProgressHandler
    ) async -> CleanupResult {
        guard !items.isEmpty else { return .empty }

        var deletedURLs: [URL] = []
        var deletedItems: [DeletedItem] = []
        var failedURLs: [(URL, Error)] = []
        var completedCount = 0

        // Keep requests small and independent so a problematic location does not block the full
        // selection. The trash mover also bounds the number of simultaneous filesystem operations.
        for start in stride(from: 0, to: items.count, by: Self.trashBatchSize) {
            guard !Task.isCancelled else {
                failedURLs.append(contentsOf: items[start...].map { ($0.url, CancellationError()) })
                break
            }
            let end = min(start + Self.trashBatchSize, items.count)
            let batch = Array(items[start..<end])
            let completedBeforeBatch = completedCount
            let result = await recycleBatch(batch) { completedInBatch in
                let overallCompleted = completedBeforeBatch + completedInBatch
                guard Self.shouldReportProgress(overallCompleted, total: items.count) else { return }
                progress(CleanupProgress(
                    phase: .movingToTrash,
                    completedCount: overallCompleted,
                    totalCount: items.count
                ))
            }
            completedCount += batch.count
            deletedURLs.append(contentsOf: result.deletedURLs)
            deletedItems.append(contentsOf: result.deletedItems)
            failedURLs.append(contentsOf: result.failedURLs)
        }

        return CleanupResult(
            deletedURLs: deletedURLs,
            deletedItems: deletedItems,
            failedURLs: failedURLs,
            totalBytesReclaimed: deletedItems.reduce(0) { $0 + $1.bytesReclaimed }
        )
    }

    private func recycleBatch(
        _ items: [PreparedDeletion],
        progress: @escaping @Sendable (Int) -> Void
    ) async -> CleanupResult {
        let moveResult = await trashMover.moveToTrash(items.map(\.url), progress: progress)
        let destinations = Dictionary(
            uniqueKeysWithValues: moveResult.destinationBySource.map {
                ($0.key.standardizedFileURL, $0.value)
            }
        )
        let alreadyMissing = Set(moveResult.alreadyMissingSources.map(\.standardizedFileURL))
        let fallbackError = moveResult.error ?? CocoaError(.fileWriteUnknown)
        let deletedItems = items.compactMap { item -> DeletedItem? in
            if alreadyMissing.contains(item.url) {
                return DeletedItem(originalURL: item.url, bytesReclaimed: 0)
            }
            guard destinations[item.url] != nil else { return nil }
            return DeletedItem(originalURL: item.url, bytesReclaimed: item.bytes)
        }
        let failed = items.compactMap { item -> (URL, Error)? in
            guard destinations[item.url] == nil, !alreadyMissing.contains(item.url) else { return nil }
            let itemError = moveResult.errorBySource[item.url] ?? fallbackError
            let error: Error = Self.isAppContainer(item.url)
                ? CleanupError.containerAuthorizationRequired(item.url, itemError)
                : itemError
            return (item.url, error)
        }

        return CleanupResult(
            deletedURLs: items.compactMap { destinations[$0.url] },
            deletedItems: deletedItems,
            failedURLs: failed,
            totalBytesReclaimed: deletedItems.reduce(0) { $0 + $1.bytesReclaimed }
        )
    }

    private static let trashBatchSize = 100
    private static let maximumConcurrentPreparationTasks = 6

    private static func prepare(
        _ urls: [URL],
        precomputedBytes: [URL: Int64],
        methodResolver: CleanupMethodResolver,
        progress: @escaping CleanupProgressHandler
    ) async -> (items: [PreparedDeletion], failures: [(URL, Error)]) {
        await withTaskGroup(of: PreparedDeletionResult.self) { group in
            var pending = urls.makeIterator()
            func addNextPreparation() {
                guard let url = pending.next() else { return }
                group.addTask(priority: .userInitiated) {
                    prepareSynchronously(url, precomputedBytes: precomputedBytes, methodResolver: methodResolver)
                }
            }

            for _ in 0..<min(maximumConcurrentPreparationTasks, urls.count) {
                addNextPreparation()
            }

            var items: [PreparedDeletion] = []
            var failures: [(URL, Error)] = []
            var completedCount = 0
            while let result = await group.next() {
                completedCount += 1
                if shouldReportProgress(completedCount, total: urls.count) {
                    progress(CleanupProgress(
                        phase: .preparing,
                        completedCount: completedCount,
                        totalCount: urls.count
                    ))
                }
                switch result {
                case let .ready(item): items.append(item)
                case let .failed(url, error): failures.append((url, error))
                case let .cancelled(url): failures.append((url, CancellationError()))
                }
                addNextPreparation()
            }
            return (items.sorted { $0.url.path < $1.url.path }, failures)
        }
    }

    private static func prepareSynchronously(
        _ url: URL,
        precomputedBytes: [URL: Int64],
        methodResolver: CleanupMethodResolver
    ) -> PreparedDeletionResult {
        let fileManager = FileManager.default
        guard !Task.isCancelled else { return .cancelled(url) }

        guard !CleanupRootGuard.refuses(url) else {
            return .failed(url, CleanupError.essentialLocation(url))
        }
        guard !SystemJunkProtectionPolicy.protects(url) else {
            return .failed(url, CleanupError.protectedSystemItem(url))
        }

        let attributes: [FileAttributeKey: Any]?
        do {
            attributes = try FileItemExistence.attributes(at: url, fileManager: fileManager)
        } catch {
            return .failed(url, error)
        }
        let method = methodResolver.method(for: url)
        // A missing item reclaims nothing; it is still reported as removed so the finding prunes.
        guard attributes != nil else {
            return .ready(PreparedDeletion(url: url.standardizedFileURL, bytes: 0, method: method))
        }

        let size = precomputedBytes[url.standardizedFileURL]
            ?? sizeOfItem(at: url, fileManager: fileManager)
        guard let size else {
            return .cancelled(url)
        }
        guard !Task.isCancelled else { return .cancelled(url) }

        return .ready(PreparedDeletion(url: url.standardizedFileURL, bytes: size, method: method))
    }

    private static func removePermanently(
        _ items: [PreparedDeletion],
        progress: @escaping CleanupProgressHandler
    ) async -> CleanupResult {
        guard !items.isEmpty else { return .empty }

        return await withTaskGroup(of: CleanupResult.self) { group in
            var pending = items.makeIterator()
            func addNextRemoval() {
                guard let item = pending.next() else { return }
                group.addTask(priority: .userInitiated) {
                    Self.removePermanently(item)
                }
            }

            let maxConcurrent = min(maximumConcurrentPreparationTasks, items.count)
            for _ in 0..<maxConcurrent {
                addNextRemoval()
            }

            var deletedURLs: [URL] = []
            var deletedItems: [DeletedItem] = []
            var failedURLs: [(URL, Error)] = []
            var completedCount = 0
            while let result = await group.next() {
                completedCount += 1
                deletedURLs.append(contentsOf: result.deletedURLs)
                deletedItems.append(contentsOf: result.deletedItems)
                failedURLs.append(contentsOf: result.failedURLs)
                if shouldReportProgress(completedCount, total: items.count) {
                    progress(CleanupProgress(
                        phase: .permanentlyDeleting,
                        completedCount: completedCount,
                        totalCount: items.count
                    ))
                }
                addNextRemoval()
            }
            return CleanupResult(
                deletedURLs: deletedURLs,
                deletedItems: deletedItems,
                failedURLs: failedURLs,
                totalBytesReclaimed: deletedItems.reduce(0) { $0 + $1.bytesReclaimed }
            )
        }
    }

    private static func removePermanently(_ item: PreparedDeletion) -> CleanupResult {
        guard !Task.isCancelled else {
            return CleanupResult(
                deletedURLs: [],
                deletedItems: [],
                failedURLs: [(item.url, CancellationError())],
                totalBytesReclaimed: 0
            )
        }

        do {
            let outcome = try PermanentItemRemover.remove(item.url)
            let bytes = outcome == .removed ? item.bytes : 0
            let deleted = DeletedItem(originalURL: item.url, bytesReclaimed: bytes, method: .deletePermanently)
            return CleanupResult(
                deletedURLs: [item.url],
                deletedItems: [deleted],
                failedURLs: [],
                totalBytesReclaimed: bytes
            )
        } catch {
            return CleanupResult(
                deletedURLs: [],
                deletedItems: [],
                failedURLs: [(item.url, error)],
                totalBytesReclaimed: 0
            )
        }
    }

    private static func shouldReportProgress(_ completedCount: Int, total: Int) -> Bool {
        completedCount == total || completedCount.isMultiple(of: max(1, total / 100))
    }

    private static func isAppContainer(_ url: URL) -> Bool {
        [SystemJunkPaths.containers, SystemJunkPaths.groupContainers].contains { root in
            url.standardizedFileURL == root.standardizedFileURL
                || root.isAncestor(of: url)
        }
    }

    /// "Empty the Trash" selects the Trash folder itself, which must survive; its contents are
    /// what gets removed.
    static func expandingTrashRoots(_ urls: [URL], fileManager: FileManager = .default) -> [URL] {
        urls.flatMap { url -> [URL] in
            guard let root = CleanupRootGuard.trashRoots.first(where: { $0.matchesFilesystemURL(url) }) else {
                return [url]
            }
            return (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        }
    }

    /// Deleting both a directory and one of its descendants concurrently races the filesystem:
    /// whichever task wins makes the other path disappear and turns a successful cleanup into a
    /// false failure. Keep the highest selected ancestor only, while preserving distinct siblings.
    /// Runs in O(n · depth): each path checks its own ancestors against a set instead of comparing
    /// against every other selected path.
    static func normalizedDeletionURLs(_ urls: [URL]) -> [URL] {
        var urlByPath: [String: URL] = [:]
        for url in urls {
            let standardized = url.standardizedFileURL
            urlByPath[standardized.normalizedFilesystemPath] = standardized
        }
        let selectedPaths = Set(urlByPath.keys)
        let kept = urlByPath.filter { path, _ in
            var current = path
            while current != "/", !current.isEmpty {
                current = (current as NSString).deletingLastPathComponent
                if selectedPaths.contains(current) { return false }
            }
            return true
        }
        return kept.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .compactMap { urlByPath[$0] }
    }

    private static func sizeOfItem(at url: URL, fileManager: FileManager) -> Int64? {
        guard !Task.isCancelled else { return nil }

        let resourceKeys: [URLResourceKey] = [.fileAllocatedSizeKey, .fileSizeKey, .isDirectoryKey]
        let values = try? url.resourceValues(forKeys: Set(resourceKeys))

        if values?.isDirectory == true {
            return directorySize(at: url, fileManager: fileManager)
        }

        return Int64(values?.fileAllocatedSize ?? values?.fileSize ?? 0)
    }

    private static func directorySize(at url: URL, fileManager: FileManager) -> Int64? {
        let total = FileSystemItemSizer.allocatedSize(of: url, fileManager: fileManager)
        return Task.isCancelled ? nil : total
    }
}

private struct PreparedDeletion: Sendable {
    let url: URL
    let bytes: Int64
    let method: CleanupMethod
}

private enum PreparedDeletionResult: Sendable {
    case ready(PreparedDeletion)
    case failed(URL, any Error)
    case cancelled(URL)
}
