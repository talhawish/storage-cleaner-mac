import Foundation
import XCTest
@testable import StorageCleaner

final class FileCandidateRetainLargestTests: XCTestCase {
    private func candidate(_ bytes: Int64, _ name: String? = nil) -> FileCandidate {
        FileCandidate(url: URL(fileURLWithPath: "/tmp/\(name ?? "file-\(bytes)")"), bytes: bytes)
    }

    func testRetainsTheKLargestAcrossManyInserts() {
        var generator = SystemRandomNumberGenerator()
        let sizes = (0..<5_000).map { _ in Int64.random(in: 1...10_000_000, using: &generator) }
        let limit = 37
        var retained: [FileCandidate] = []

        for (index, size) in sizes.enumerated() {
            retained.retainLargest(candidate(size, "file-\(index)"), limit: limit)
            XCTAssertLessThanOrEqual(retained.count, limit)
        }

        XCTAssertEqual(
            retained.map(\.bytes).sorted(by: >),
            Array(sizes.sorted(by: >).prefix(limit)),
            "the heap must keep exactly the k largest byte sizes"
        )
    }

    func testBelowLimitKeepsDiscoveryOrder() {
        var retained: [FileCandidate] = []
        for size: Int64 in [30, 10, 20] {
            retained.retainLargest(candidate(size), limit: 5)
        }

        XCTAssertEqual(retained.map(\.bytes), [30, 10, 20])
    }

    func testSmallerOrEqualCandidatesNeverEvictOnceFull() {
        var retained: [FileCandidate] = []
        for size: Int64 in [50, 40, 60] {
            retained.retainLargest(candidate(size), limit: 3)
        }

        retained.retainLargest(candidate(40, "tie"), limit: 3)
        retained.retainLargest(candidate(5), limit: 3)

        XCTAssertEqual(Set(retained.map(\.bytes)), [40, 50, 60])
        XCTAssertFalse(retained.contains { $0.url.lastPathComponent == "tie" }, "ties keep the incumbent")
    }

    func testLargerCandidateEvictsTheCurrentSmallest() {
        var retained: [FileCandidate] = []
        for size: Int64 in [50, 40, 60] {
            retained.retainLargest(candidate(size), limit: 3)
        }

        retained.retainLargest(candidate(45), limit: 3)
        retained.retainLargest(candidate(100), limit: 3)

        XCTAssertEqual(Set(retained.map(\.bytes)), [50, 60, 100])
    }

    func testLimitOfOneKeepsTheMaximum() {
        var retained: [FileCandidate] = []
        for size: Int64 in [3, 9, 1, 7] {
            retained.retainLargest(candidate(size), limit: 1)
        }

        XCTAssertEqual(retained.map(\.bytes), [9])
    }

    func testNonPositiveLimitRetainsNothing() {
        var retained: [FileCandidate] = []
        retained.retainLargest(candidate(10), limit: 0)
        retained.retainLargest(candidate(10), limit: -1)

        XCTAssertTrue(retained.isEmpty)
    }
}
