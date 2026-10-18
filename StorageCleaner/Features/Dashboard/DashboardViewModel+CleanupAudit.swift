import Foundation

/// Standalone helper that turns the URLs reclaimed by a `CleanupService` into
/// the `CleanupAuditEntry` values that the `ScanHistoryStore` persists. Lives
/// in its own file so the main `DashboardViewModel` body stays under the
/// 600-line type-body cap (SwiftLint's `file_length` rule).
///
/// Attribution rules, in order:
/// 1. If a dashboard finding already covers the URL (via
///    `FindingPathIndex.covers(_:)`), use the finding's `kind`.
/// 2. Otherwise, look up the URL against the `CleanupOptionsRegistry`'s
///    registered paths and use the matching option's `storageKind`. This is
///    the path that lets Quick Clean cleanups — including those run before
///    any scan — leave a correctly-attributed audit record.
/// 3. As a last resort, attribute the URL to `.junkFiles` so the action has
///    a permanent home in history rather than disappearing silently.
@MainActor
enum CleanupAuditRecorder {
    static func record(
        reclaimedBytesByURL: [URL: Int64],
        snapshot: ScanSnapshot?,
        historyStore: (any ScanHistoryStore)?,
        disk: ScanDiskSnapshot
    ) {
        guard let historyStore, !reclaimedBytesByURL.isEmpty else { return }

        var attributedBytes: [StorageFindingKind: Int64] = [:]
        var attributedURLs: [StorageFindingKind: [URL]] = [:]
        let indexes = (snapshot?.findings ?? []).map { ($0.kind, FindingPathIndex($0)) }

        for (url, bytes) in reclaimedBytesByURL {
            let kind = Self.kind(for: url, indexes: indexes)
            attributedBytes[kind, default: 0] += bytes
            attributedURLs[kind, default: []].append(url)
        }

        let entries = attributedBytes.keys
            .sorted { $0.rawValue < $1.rawValue }
            .map { kind in
                CleanupAuditEntry(
                    kind: kind,
                    bytesReclaimed: attributedBytes[kind, default: 0],
                    itemCount: attributedURLs[kind, default: []].count,
                    samplePaths: Self.samplePaths(from: attributedURLs[kind, default: []])
                )
            }
        historyStore.recordCleanupActions(entries, disk: disk)
    }

    private static let samplePathLimit = 5

    /// Truncates a sequence of URLs to the first `samplePathLimit` items.
    /// Shared by every audit-emitting call site in `DashboardViewModel` so
    /// they all surface a consistent "what was deleted" preview in Cleanup
    /// History.
    static func samplePaths<S: Sequence>(from paths: S) -> [URL] where S.Element == URL {
        Array(paths.prefix(samplePathLimit))
    }

    private static func kind(
        for url: URL,
        indexes: [(StorageFindingKind, FindingPathIndex)]
    ) -> StorageFindingKind {
        if let (kind, _) = indexes.first(where: { $0.1.covers(url) }) {
            return kind
        }
        if let optionKind = CleanupOptionsRegistry.storageKind(forURL: url) {
            return optionKind
        }
        return .junkFiles
    }
}

// MARK: - Path matching

/// Normalized-path index of every URL a finding tracks. Answers "does this finding account for
/// `url`?" — an exact match, or `url` lying inside a tracked folder — by walking `url`'s ancestors
/// in O(depth), instead of comparing against every tracked path. Cleanup reconciliation runs on
/// the main actor, so building one index per finding keeps large deletions from freezing the UI.
struct FindingPathIndex {
    private let paths: Set<String>

    init(_ finding: StorageFinding) {
        paths = Set(finding.trackedURLs.map(\.normalizedFilesystemPath))
    }

    func covers(_ url: URL) -> Bool {
        trackedPath(covering: url) != nil
    }

    /// The tracked path equal to `url` or nearest above it, as a normalized path.
    func trackedPath(covering url: URL) -> String? {
        var current = url.normalizedFilesystemPath
        while true {
            if paths.contains(current) { return current }
            guard current != "/", !current.isEmpty else { return nil }
            current = (current as NSString).deletingLastPathComponent
        }
    }
}
