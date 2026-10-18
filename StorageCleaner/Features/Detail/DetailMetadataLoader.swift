import Foundation

/// What the category detail list needs about one row: its metadata and whether it can be
/// drilled into.
struct DetailLoadedItem: Equatable, Sendable {
    let metadata: DetailFileMetadata
    let isOpenable: Bool

    /// Reads one row's details. Uses the scan-time size when known so multi-GB folders such as
    /// DerivedData are never re-measured; only uncaptured paths are sized. Run off the main actor.
    static func load(
        for url: URL,
        precomputedBytes: Int64?,
        findingKind: StorageFindingKind,
        includingHiddenFiles: Bool
    ) -> DetailLoadedItem {
        let metadata = DetailFileMetadata.load(for: url, precomputedBytes: precomputedBytes, findingKind: findingKind)
        return DetailLoadedItem(
            metadata: metadata,
            isOpenable: metadata.exists
                && DetailDirectoryChildren.hasChildren(for: url, includingHiddenFiles: includingHiddenFiles)
        )
    }
}

/// Loads row metadata for the category detail list with bounded concurrency, publishing results
/// in small batches so the list fills in progressively without re-sorting on every item.
enum DetailMetadataLoader {
    static let maxConcurrentLoads = 3
    static let flushInterval: Duration = .milliseconds(150)

    /// The URLs in `urls` that still need loading, each once. A URL already loaded is skipped
    /// unless a rescan reported a different size for it. Scan-sized URLs come first: they only
    /// need a `stat`, while the rest must be measured recursively.
    static func pendingURLs(
        in urls: [URL],
        loaded: [URL: DetailFileMetadata],
        scanBytes: [URL: Int64]
    ) -> [URL] {
        var seen = Set<URL>()
        let pending = urls.filter { url in
            guard seen.insert(url).inserted else { return false }
            guard let existing = loaded[url] else { return true }
            guard existing.exists, let bytes = scanBytes[url] else { return false }
            return existing.bytes != bytes
        }
        return pending.filter { scanBytes[$0] != nil } + pending.filter { scanBytes[$0] == nil }
    }

    /// The best size known for `url` without touching disk: loaded metadata first, then the scan.
    static func knownBytes(for url: URL, loaded: [URL: DetailFileMetadata], scanBytes: [URL: Int64]) -> Int64? {
        loaded[url]?.bytes ?? scanBytes[url]
    }

    static func knownBytesByURL(
        for urls: [URL],
        loaded: [URL: DetailFileMetadata],
        scanBytes: [URL: Int64]
    ) -> [URL: Int64] {
        urls.reduce(into: [:]) { result, url in
            result[url] = knownBytes(for: url, loaded: loaded, scanBytes: scanBytes)
        }
    }

    /// Streams batches of loaded items for `urls`. At most `maxConcurrency` loads run at once;
    /// finished items are flushed every `flushInterval` and once more at the end. Cancelling
    /// the consumer cancels the outstanding loads.
    static func batches(
        for urls: [URL],
        maxConcurrency: Int = maxConcurrentLoads,
        flushInterval: Duration = flushInterval,
        load: @escaping @Sendable (URL) -> DetailLoadedItem
    ) -> AsyncStream<[URL: DetailLoadedItem]> {
        AsyncStream { continuation in
            let worker = Task.detached(priority: .utility) {
                await loadBatches(
                    urls: urls,
                    maxConcurrency: max(1, maxConcurrency),
                    flushInterval: flushInterval,
                    load: load
                ) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    private enum Event: Sendable {
        case loaded(URL, DetailLoadedItem)
        case flush
    }

    private static func loadBatches(
        urls: [URL],
        maxConcurrency: Int,
        flushInterval: Duration,
        load: @escaping @Sendable (URL) -> DetailLoadedItem,
        emit: ([URL: DetailLoadedItem]) -> Void
    ) async {
        guard !urls.isEmpty else { return }
        await withTaskGroup(of: Event?.self) { group in
            var queue = urls[...]
            var inFlight = 0
            var batch: [URL: DetailLoadedItem] = [:]

            startLoads(in: &group, from: &queue, inFlight: &inFlight, limit: maxConcurrency, load: load)
            group.addTask { await flushTick(after: flushInterval) }

            while let event = await group.next() {
                switch event {
                case let .loaded(url, item)?:
                    batch[url] = item
                    inFlight -= 1
                case nil:
                    inFlight -= 1
                case .flush?:
                    if !batch.isEmpty { emit(batch) }
                    batch = [:]
                    if inFlight > 0, !Task.isCancelled {
                        group.addTask { await flushTick(after: flushInterval) }
                    }
                    continue
                }

                startLoads(in: &group, from: &queue, inFlight: &inFlight, limit: maxConcurrency, load: load)
                // Wake the pending tick so the final batch is not held back for an interval.
                if inFlight == 0 { group.cancelAll() }
            }
            if !batch.isEmpty { emit(batch) }
        }
    }

    private static func startLoads(
        in group: inout TaskGroup<Event?>,
        from queue: inout ArraySlice<URL>,
        inFlight: inout Int,
        limit: Int,
        load: @escaping @Sendable (URL) -> DetailLoadedItem
    ) {
        while inFlight < limit, !Task.isCancelled, let url = queue.popFirst() {
            group.addTask { Task.isCancelled ? nil : .loaded(url, load(url)) }
            inFlight += 1
        }
    }

    private static func flushTick(after interval: Duration) async -> Event? {
        try? await Task.sleep(for: interval)
        return .flush
    }
}
