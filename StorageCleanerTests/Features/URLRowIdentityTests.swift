import XCTest
@testable import StorageCleaner

final class URLRowIdentityTests: XCTestCase {
    func testRowsGiveDuplicateURLsDistinctIDs() {
        let url = URL(filePath: "/tmp/repeated-cache")

        let rows = URLRowIdentity.rows(for: [url, url])

        XCTAssertEqual(rows.map(\.url), [url, url])
        XCTAssertEqual(rows.map(\.id.occurrence), [0, 1])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    func testRowIdentityFollowsURLWhenListIsReordered() {
        let first = URL(filePath: "/tmp/first")
        let second = URL(filePath: "/tmp/second")

        let original = URLRowIdentity.rows(for: [first, second])
        let reordered = URLRowIdentity.rows(for: [second, first])

        XCTAssertEqual(original[0].id, reordered[1].id)
        XCTAssertEqual(original[1].id, reordered[0].id)
    }
}
