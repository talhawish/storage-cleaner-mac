import Foundation

/// The Large Files list for one location filter and size threshold, derived once per input
/// change instead of re-filtering and re-sorting every record on each render.
struct LargeFileListing: Equatable {
    /// Records over the threshold in the chosen location, largest first.
    let records: [FindingFileRecord]
    let totalBytes: Int64
    /// Whether any record lives in the chosen location, regardless of the threshold.
    let hasLocationMatches: Bool

    static let empty = LargeFileListing(records: [], totalBytes: 0, hasLocationMatches: false)

    init(records: [FindingFileRecord], location: LargeFileLocationFilter, thresholdBytes: Int64) {
        let inLocation = records.filter { location.contains($0.url) }
        let matching = inLocation
            .filter { $0.bytes >= thresholdBytes }
            .sorted { $0.bytes > $1.bytes }
        self.init(
            records: matching,
            totalBytes: matching.reduce(0) { $0 + $1.bytes },
            hasLocationMatches: !inLocation.isEmpty
        )
    }

    private init(records: [FindingFileRecord], totalBytes: Int64, hasLocationMatches: Bool) {
        self.records = records
        self.totalBytes = totalBytes
        self.hasLocationMatches = hasLocationMatches
    }
}

enum LargeFileLocationFilter: String, CaseIterable {
    case all
    case desktop
    case downloads
    case documents
    case pictures
    case movies

    var title: String {
        switch self {
        case .all: "All"
        case .desktop: "Desktop"
        case .downloads: "Downloads"
        case .documents: "Documents"
        case .pictures: "Pictures"
        case .movies: "Movies"
        }
    }

    func contains(_ url: URL) -> Bool {
        guard self != .all else { return true }
        return url.standardizedFileURL.pathComponents.contains(title)
    }
}
