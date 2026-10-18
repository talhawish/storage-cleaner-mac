import XCTest
@testable import StorageCleaner

final class MediaRecordCatalogTests: XCTestCase {
    private let photo = URL(filePath: "/Users/test/Desktop/Screenshot 1.png")
    private let video = URL(filePath: "/Users/test/Desktop/Recording.mov")
    private let unsized = URL(filePath: "/Users/test/Desktop/Alpha.jpg")

    func testBuildUsesScanSizesAndMeasuresOnlyUncapturedPaths() {
        var measured: [URL] = []
        var dated: [URL] = []

        let catalog = MediaRecordCatalog.build(
            from: [finding(paths: [photo, video, unsized], pathBytes: [photo: 100, video: 300])],
            measureSize: { url in
                measured.append(url)
                return 50
            },
            modificationDate: { url in
                dated.append(url)
                return Date(timeIntervalSince1970: 1)
            }
        )

        XCTAssertEqual(measured, [unsized])
        XCTAssertEqual(dated, [photo, video, unsized])
        XCTAssertEqual(catalog.records.map(\.size), [100, 300, 50])
        XCTAssertEqual(catalog.records.map(\.isVideo), [false, true, false])
        XCTAssertEqual(catalog.imageCount, 2)
        XCTAssertEqual(catalog.videoCount, 1)
    }

    func testBuildSharesScanSizesAcrossFindingsAndDropsRepeatedPaths() {
        let catalog = MediaRecordCatalog.build(
            from: [
                finding(paths: [photo], pathBytes: [video: 300]),
                finding(paths: [video, photo], pathBytes: [photo: 100])
            ],
            measureSize: { _ in
                XCTFail("Every path has a scan-time size")
                return 0
            },
            modificationDate: { _ in .distantPast }
        )

        XCTAssertEqual(catalog.records.map(\.url), [photo, video])
        XCTAssertEqual(catalog.records.map(\.size), [100, 300])
        XCTAssertEqual(catalog.urls, [photo, video])
    }

    func testSelectionTotalsAndDeleteBreakdownUseRecordSizes() {
        let catalog = MediaRecordCatalog(records: [
            record(photo, size: 100),
            record(video, size: 300, isVideo: true)
        ])

        XCTAssertEqual(catalog.totalBytes(of: [photo, video, unsized]), 400)
        XCTAssertEqual(catalog.totalBytes(of: []), 0)
        XCTAssertEqual(catalog.bytesByURL(for: [video, unsized]), [video: 300])
    }

    func testQueryFiltersByTypeAndSearchThenSorts() {
        let records = [
            record(photo, size: 100, date: 2),
            record(video, size: 300, date: 1, isVideo: true),
            record(unsized, size: 200, date: 3)
        ]

        XCTAssertEqual(
            MediaRecordQuery(searchText: "", filter: .all, sortOption: .sizeDesc).apply(to: records).map(\.url),
            [video, unsized, photo]
        )
        XCTAssertEqual(
            MediaRecordQuery(searchText: "", filter: .images, sortOption: .dateDesc).apply(to: records).map(\.url),
            [unsized, photo]
        )
        XCTAssertEqual(
            MediaRecordQuery(searchText: "", filter: .videos, sortOption: .sizeAsc).apply(to: records).map(\.url),
            [video]
        )
        XCTAssertEqual(
            MediaRecordQuery(searchText: "screenSHOT", filter: .all, sortOption: .nameAsc).apply(to: records)
                .map(\.url),
            [photo]
        )
        XCTAssertEqual(
            MediaRecordQuery(searchText: "", filter: .all, sortOption: .nameAsc).apply(to: records).map(\.url),
            [unsized, video, photo]
        )
    }

    private func finding(paths: [URL], pathBytes: [URL: Int64]) -> StorageFinding {
        StorageFinding(
            kind: .screenshots,
            domain: .media,
            bytes: 0,
            itemCount: paths.count,
            safety: .review,
            examples: [],
            filePaths: paths,
            pathBytes: pathBytes
        )
    }

    private func record(_ url: URL, size: Int64, date: TimeInterval = 0, isVideo: Bool = false) -> MediaFileRecord {
        MediaFileRecord(
            url: url,
            size: size,
            modificationDate: Date(timeIntervalSince1970: date),
            isVideo: isVideo
        )
    }
}
