import Foundation

/// Everything that decides which rows the category detail list shows and in what order.
///
/// The view recomputes `result()` only when one of these inputs changes, instead of
/// re-filtering and re-sorting thousands of paths on every selection toggle. Equality stays
/// cheap per render because unchanged arrays, sets, and dictionaries share storage.
struct DetailURLListing: Equatable {
    struct Result {
        let rows: [IdentifiedURLRow]
        let urls: [URL]
        /// Items at the current level after removals, before the search filter.
        let levelCount: Int
    }

    let urls: [URL]
    let removedURLs: Set<URL>
    let searchText: String
    let sortOption: CategoryDetailView.SortOption
    let metadata: [URL: DetailFileMetadata]
    let scanBytes: [URL: Int64]

    func result() -> Result {
        let current = urls.filter { !removedURLs.contains($0) }
        // Resolve each sort key once, rather than two dictionary lookups per comparison.
        let entries = current.map(entry(for:))
        let matching = searchText.isEmpty ? entries : entries.filter { entry in
            entry.name.localizedCaseInsensitiveContains(searchText)
                || entry.url.deletingLastPathComponent().path.localizedCaseInsensitiveContains(searchText)
        }
        let sorted = sortedEntries(matching).map(\.url)
        return Result(rows: URLRowIdentity.rows(for: sorted), urls: sorted, levelCount: current.count)
    }

    private struct Entry {
        let url: URL
        let name: String
        let bytes: Int64
        /// Read from loaded metadata, never by stat-ing the file on the main actor.
        let modifiedAt: Date
    }

    private func entry(for url: URL) -> Entry {
        let loaded = metadata[url]
        return Entry(
            url: url,
            name: loaded?.displayName ?? url.lastPathComponent,
            bytes: DetailMetadataLoader.knownBytes(for: url, loaded: metadata, scanBytes: scanBytes) ?? 0,
            modifiedAt: loaded?.modifiedAt ?? .distantPast
        )
    }

    private func sortedEntries(_ entries: [Entry]) -> [Entry] {
        switch sortOption {
        case .sizeDesc:
            entries.sorted { $0.bytes > $1.bytes }
        case .sizeAsc:
            entries.sorted { $0.bytes < $1.bytes }
        case .nameAsc:
            entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .nameDesc:
            entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        case .dateAsc:
            entries.sorted { $0.modifiedAt < $1.modifiedAt }
        case .dateDesc:
            entries.sorted { $0.modifiedAt > $1.modifiedAt }
        }
    }
}
