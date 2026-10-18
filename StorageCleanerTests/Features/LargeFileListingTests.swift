import XCTest
@testable import StorageCleaner

final class LargeFileListingTests: XCTestCase {
    private let downloadsDMG = URL(filePath: "/Users/test/Downloads/installer.dmg")
    private let downloadsZip = URL(filePath: "/Users/test/Downloads/archive.zip")
    private let moviesClip = URL(filePath: "/Users/test/Movies/clip.mov")

    func testFiltersByThresholdAndSortsLargestFirst() {
        let listing = LargeFileListing(records: records, location: .all, thresholdBytes: 200)

        XCTAssertEqual(listing.records.map(\.url), [moviesClip, downloadsDMG])
        XCTAssertEqual(listing.totalBytes, 800)
        XCTAssertTrue(listing.hasLocationMatches)
    }

    func testFiltersByLocation() {
        let listing = LargeFileListing(records: records, location: .downloads, thresholdBytes: 0)

        XCTAssertEqual(listing.records.map(\.url), [downloadsDMG, downloadsZip])
        XCTAssertEqual(listing.totalBytes, 400)
    }

    func testReportsLocationMatchesEvenWhenThresholdHidesThem() {
        let listing = LargeFileListing(records: records, location: .downloads, thresholdBytes: 1_000)

        XCTAssertTrue(listing.records.isEmpty)
        XCTAssertEqual(listing.totalBytes, 0)
        XCTAssertTrue(listing.hasLocationMatches)
    }

    func testReportsNoLocationMatches() {
        let listing = LargeFileListing(records: records, location: .pictures, thresholdBytes: 0)

        XCTAssertEqual(listing, .empty)
    }

    func testLocationFilterMatchesStandardizedPathComponents() {
        XCTAssertTrue(LargeFileLocationFilter.all.contains(URL(filePath: "/anywhere/file")))
        XCTAssertTrue(LargeFileLocationFilter.movies.contains(URL(filePath: "/Users/test/Desktop/../Movies/a.mov")))
        XCTAssertFalse(LargeFileLocationFilter.desktop.contains(URL(filePath: "/Users/test/Desktop/../Movies/a.mov")))
    }

    private var records: [FindingFileRecord] {
        [
            record(downloadsZip, bytes: 100),
            record(moviesClip, bytes: 500),
            record(downloadsDMG, bytes: 300)
        ]
    }

    private func record(_ url: URL, bytes: Int64) -> FindingFileRecord {
        FindingFileRecord(
            url: url,
            kind: .largeFiles,
            domain: .otherCaches,
            bytes: bytes,
            exists: true,
            modifiedAt: nil
        )
    }
}
