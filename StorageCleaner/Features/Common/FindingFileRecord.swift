import Foundation

struct FindingFileRecord: Identifiable, Equatable, Sendable {
    struct RecordID: Hashable, Sendable {
        let kind: StorageFindingKind
        let url: URL
    }

    let url: URL
    let kind: StorageFindingKind
    let domain: StorageDomain
    let bytes: Int64
    let exists: Bool
    let modifiedAt: Date?

    var id: RecordID { RecordID(kind: kind, url: url) }

    var detailMetadata: DetailFileMetadata {
        DetailFileMetadata(
            exists: exists,
            bytes: bytes,
            modifiedAt: modifiedAt,
            displayName: nil,
            parentDisplayName: nil
        )
    }
}

struct FindingFileRecordMetadata: Equatable, Sendable {
    let exists: Bool
    let bytes: Int64
    let modifiedAt: Date?

    static func load(for url: URL, precomputedBytes: Int64? = nil) -> FindingFileRecordMetadata {
        let fileManager = FileManager.default
        let exists = fileManager.fileExists(atPath: url.path)
        guard exists else {
            return FindingFileRecordMetadata(exists: false, bytes: 0, modifiedAt: nil)
        }

        let bytes: Int64 = precomputedBytes ?? StorageFormatting.itemSize(at: url)
        return FindingFileRecordMetadata(
            exists: true,
            bytes: bytes,
            modifiedAt: StorageFormatting.modificationDate(at: url)
        )
    }
}

enum FindingFileRecordBuilder {
    static func records(
        from findings: [StorageFinding],
        loadMetadata: (URL, Int64?) -> FindingFileRecordMetadata = FindingFileRecordMetadata.load(for:precomputedBytes:)
    ) -> [FindingFileRecord] {
        findings.flatMap { finding in
            finding.filePaths.map { url in
                let metadata = loadMetadata(url, finding.pathBytes[url])
                return FindingFileRecord(
                    url: url,
                    kind: finding.kind,
                    domain: finding.domain,
                    bytes: metadata.bytes,
                    exists: metadata.exists,
                    modifiedAt: metadata.modifiedAt
                )
            }
        }
    }

    static func totalSelectedBytes(selectedURLs: Set<URL>, records: [FindingFileRecord]) -> Int64 {
        let bytesByURL = bytesByURL(for: records)
        return selectedURLs.reduce(Int64(0)) { total, url in
            total + (bytesByURL[url] ?? 0)
        }
    }

    /// Sizes of `urls` as recorded in `records` (first record wins for a repeated URL), for the
    /// delete confirmation's per-item breakdown. URLs without a record are omitted.
    static func bytesByURL(for urls: [URL], records: [FindingFileRecord]) -> [URL: Int64] {
        let requested = Set(urls)
        return bytesByURL(for: records.filter { requested.contains($0.url) })
    }

    private static func bytesByURL(for records: [FindingFileRecord]) -> [URL: Int64] {
        var bytesByURL: [URL: Int64] = [:]
        for record in records where bytesByURL[record.url] == nil {
            bytesByURL[record.url] = record.bytes
        }
        return bytesByURL
    }
}

struct FindingFileRecordsIdentity: Hashable {
    private let entries: [Entry]

    init(findings: [StorageFinding]) {
        entries = findings.flatMap { finding in
            finding.filePaths.map { Entry(kind: finding.kind, path: $0.standardizedFileURL.path) }
        }
    }

    private struct Entry: Hashable {
        let kind: StorageFindingKind
        let path: String
    }
}

struct IdentifiedURLRow: Identifiable, Equatable, Sendable {
    /// The URL plus how many times it already appeared earlier in the list. Unique URLs keep the
    /// same identity when the list is re-sorted or filtered (so row state and animations follow
    /// the item, not its position); repeated URLs still get distinct identities.
    struct RowID: Hashable, Sendable {
        let url: URL
        let occurrence: Int
    }

    let id: RowID
    var url: URL { id.url }
}

enum URLRowIdentity {
    static func rows(for urls: [URL]) -> [IdentifiedURLRow] {
        var occurrences: [URL: Int] = [:]
        occurrences.reserveCapacity(urls.count)
        return urls.map { url in
            let occurrence = occurrences[url, default: 0]
            occurrences[url] = occurrence + 1
            return IdentifiedURLRow(id: IdentifiedURLRow.RowID(url: url, occurrence: occurrence))
        }
    }
}
