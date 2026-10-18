import Foundation

/// The media inventory behind a media screen, built once off the main actor.
///
/// Every record needs a `stat` for its modification date (and its size when the scan did not
/// capture one), so the catalog is assembled on a utility task and kept in view state. The
/// image/video counts and the per-URL size lookup are derived here once so selection changes
/// and keystrokes never re-walk or re-stat the whole inventory.
struct MediaRecordCatalog: Sendable {
    let records: [MediaFileRecord]
    let imageCount: Int
    let videoCount: Int
    private let bytesByURL: [URL: Int64]

    init(records: [MediaFileRecord]) {
        self.records = records
        videoCount = records.reduce(0) { $0 + ($1.isVideo ? 1 : 0) }
        imageCount = records.count - videoCount
        bytesByURL = Dictionary(records.map { ($0.url, $0.size) }, uniquingKeysWith: { first, _ in first })
    }

    var urls: Set<URL> { Set(bytesByURL.keys) }

    func totalBytes(of urls: Set<URL>) -> Int64 {
        urls.reduce(Int64(0)) { $0 + (bytesByURL[$1] ?? 0) }
    }

    /// Scan-time sizes for `urls`, for the delete confirmation's per-item breakdown.
    func bytesByURL(for urls: [URL]) -> [URL: Int64] {
        urls.reduce(into: [:]) { result, url in
            result[url] = bytesByURL[url]
        }
    }

    /// Builds one record per unique path across `findings`. Sizes come from the scan's
    /// `pathBytes` when captured; only uncaptured paths are measured. Must run off the main actor.
    static func build(
        from findings: [StorageFinding],
        measureSize: (URL) -> Int64 = StorageFormatting.fileSize(at:),
        modificationDate: (URL) -> Date = StorageFormatting.modificationDate(at:)
    ) -> MediaRecordCatalog {
        var pathBytes: [URL: Int64] = [:]
        for finding in findings {
            pathBytes.merge(finding.pathBytes, uniquingKeysWith: { first, _ in first })
        }

        var seen = Set<URL>()
        var records: [MediaFileRecord] = []
        for url in findings.lazy.flatMap(\.filePaths) where seen.insert(url).inserted {
            records.append(MediaFileRecord(
                url: url,
                size: pathBytes[url] ?? measureSize(url),
                modificationDate: modificationDate(url),
                isVideo: DependencyPaths.Media.videoExtensions.contains(url.pathExtension.lowercased())
            ))
        }
        return MediaRecordCatalog(records: records)
    }
}

/// The user's current search, type filter, and sort, applied to a catalog in one pass.
struct MediaRecordQuery: Equatable, Sendable {
    let searchText: String
    let filter: MediaFilter
    let sortOption: MediaSortOption

    func apply(to records: [MediaFileRecord]) -> [MediaFileRecord] {
        records
            .filter { record in
                filter.includes(record) && (
                    searchText.isEmpty || record.url.lastPathComponent.localizedCaseInsensitiveContains(searchText)
                )
            }
            .sorted(by: sortOption)
    }
}

extension MediaFilter {
    func includes(_ record: MediaFileRecord) -> Bool {
        switch self {
        case .all: true
        case .images: !record.isVideo
        case .videos: record.isVideo
        }
    }
}
