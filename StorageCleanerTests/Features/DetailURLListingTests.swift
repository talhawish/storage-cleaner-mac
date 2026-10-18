import XCTest
@testable import StorageCleaner

final class DetailURLListingTests: XCTestCase {
    private let alpha = URL(filePath: "/Users/test/Library/Caches/alpha")
    private let beta = URL(filePath: "/Users/test/Library/Caches/beta")
    private let gamma = URL(filePath: "/Users/test/Projects/gamma")

    func testSortsBySizeUsingScanBytesUntilMetadataLoads() {
        let result = listing(sort: .sizeDesc, metadata: [beta: metadata(bytes: 900)]).result()

        XCTAssertEqual(result.urls, [beta, gamma, alpha])
        XCTAssertEqual(result.rows.map(\.url), result.urls)
        XCTAssertEqual(result.levelCount, 3)
    }

    func testSortsByDisplayNameAndDate() {
        let loaded = [
            alpha: metadata(bytes: 1, modifiedAt: 30),
            beta: metadata(bytes: 1, modifiedAt: 10, displayName: "Zulu"),
            gamma: metadata(bytes: 1, modifiedAt: 20)
        ]

        XCTAssertEqual(listing(sort: .nameAsc, metadata: loaded).result().urls, [alpha, gamma, beta])
        XCTAssertEqual(listing(sort: .nameDesc, metadata: loaded).result().urls, [beta, gamma, alpha])
        XCTAssertEqual(listing(sort: .dateAsc, metadata: loaded).result().urls, [beta, gamma, alpha])
        XCTAssertEqual(listing(sort: .dateDesc, metadata: loaded).result().urls, [alpha, gamma, beta])
        XCTAssertEqual(listing(sort: .sizeAsc, metadata: [:]).result().urls, [alpha, gamma, beta])
    }

    func testSearchMatchesNameOrParentPathAndKeepsLevelCount() {
        let byParent = listing(sort: .nameAsc, searchText: "caches").result()
        let byDisplayName = listing(
            sort: .nameAsc,
            searchText: "zulu",
            metadata: [beta: metadata(bytes: 1, displayName: "Zulu")]
        ).result()

        XCTAssertEqual(byParent.urls, [alpha, beta])
        XCTAssertEqual(byParent.levelCount, 3)
        XCTAssertEqual(byDisplayName.urls, [beta])
    }

    func testRemovedURLsAreExcludedFromRowsAndCount() {
        let result = listing(sort: .nameAsc, removed: [beta]).result()

        XCTAssertEqual(result.urls, [alpha, gamma])
        XCTAssertEqual(result.levelCount, 2)
    }

    private func listing(
        sort: CategoryDetailView.SortOption,
        searchText: String = "",
        removed: Set<URL> = [],
        metadata: [URL: DetailFileMetadata] = [:]
    ) -> DetailURLListing {
        DetailURLListing(
            urls: [alpha, beta, gamma],
            removedURLs: removed,
            searchText: searchText,
            sortOption: sort,
            metadata: metadata,
            scanBytes: [alpha: 100, beta: 300, gamma: 200]
        )
    }

    private func metadata(
        bytes: Int64,
        modifiedAt: TimeInterval? = nil,
        displayName: String? = nil
    ) -> DetailFileMetadata {
        DetailFileMetadata(
            exists: true,
            bytes: bytes,
            modifiedAt: modifiedAt.map(Date.init(timeIntervalSince1970:)),
            displayName: displayName,
            parentDisplayName: nil
        )
    }
}
