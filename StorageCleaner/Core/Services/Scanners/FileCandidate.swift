import Foundation

struct FileCandidate: Equatable, Sendable {
    let url: URL
    let bytes: Int64
}

/// A regular file observed during traversal, carrying the metadata the
/// enumeration already fetched so matchers never re-stat the file. This is
/// what makes one shared directory walk reusable by every pattern scanner.
struct FileRecord: Equatable, Sendable {
    let url: URL
    /// Allocated size captured from the enumeration's prefetched resource values.
    let bytes: Int64
    /// Modification date captured with the size so age-based scanners do not stat every match.
    let modificationDate: Date?
    let pathExtensionLowercased: String
    let nameLowercased: String

    init(url: URL, bytes: Int64, modificationDate: Date? = nil) {
        self.url = url
        self.bytes = bytes
        self.modificationDate = modificationDate
        pathExtensionLowercased = url.pathExtension.lowercased()
        nameLowercased = url.lastPathComponent.lowercased()
    }
}

extension [FileCandidate] {
    /// Inserts `candidate` while keeping at most `limit` of the largest
    /// candidates by byte size. Shared by every traversal implementation so
    /// `prioritizeLargest` behaves identically with or without the snapshot cache.
    ///
    /// Below `limit` candidates are appended in discovery order. Once the array
    /// fills it is kept as a binary min-heap on `bytes` (smallest at index 0),
    /// so each further insert costs O(log limit) instead of a linear scan.
    /// Grow a retained array only through this method; consumers must not rely
    /// on element order once the limit has been reached.
    mutating func retainLargest(_ candidate: FileCandidate, limit: Int) {
        guard limit > 0 else { return }
        guard count >= limit else {
            append(candidate)
            if count == limit {
                heapifySmallestFirst()
            }
            return
        }

        guard self[0].bytes < candidate.bytes else { return }
        self[0] = candidate
        siftDownSmallestFirst(from: 0)
    }

    private mutating func heapifySmallestFirst() {
        for index in stride(from: count / 2 - 1, through: 0, by: -1) {
            siftDownSmallestFirst(from: index)
        }
    }

    private mutating func siftDownSmallestFirst(from start: Int) {
        var parent = start
        while true {
            let left = 2 * parent + 1
            let right = left + 1
            var smallest = parent
            if left < count, self[left].bytes < self[smallest].bytes {
                smallest = left
            }
            if right < count, self[right].bytes < self[smallest].bytes {
                smallest = right
            }
            guard smallest != parent else { return }
            swapAt(parent, smallest)
            parent = smallest
        }
    }
}

struct FileCollectionResult: Equatable, Sendable {
    let candidates: [FileCandidate]
    let inspectedItemCount: Int
}

extension FileCandidate {
    var displayName: String {
        url.lastPathComponent
    }
}
