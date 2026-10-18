import Foundation
import XCTest
@testable import StorageCleaner

final class DetailMetadataLoaderTests: XCTestCase {
    private let derivedData = URL(filePath: "/Users/test/Library/Developer/Xcode/DerivedData")
    private let archives = URL(filePath: "/Users/test/Library/Developer/Xcode/Archives")
    private let unsized = URL(filePath: "/Users/test/Library/Developer/Xcode/Unsized")

    func testPendingURLsSkipsLoadedRowsAndDuplicates() {
        let pending = DetailMetadataLoader.pendingURLs(
            in: [derivedData, archives, derivedData],
            loaded: [derivedData: metadata(bytes: 500)],
            scanBytes: [derivedData: 500, archives: 200]
        )

        XCTAssertEqual(pending, [archives])
    }

    func testPendingURLsReloadsRowsWhoseScanSizeChanged() {
        let pending = DetailMetadataLoader.pendingURLs(
            in: [derivedData, archives],
            loaded: [derivedData: metadata(bytes: 500), archives: metadata(bytes: 0, exists: false)],
            scanBytes: [derivedData: 900, archives: 200]
        )

        XCTAssertEqual(pending, [derivedData], "Missing rows are not re-stat-ed on every pass")
    }

    func testPendingURLsQueuesScanSizedRowsBeforeRowsThatNeedMeasuring() {
        let pending = DetailMetadataLoader.pendingURLs(
            in: [unsized, derivedData, archives],
            loaded: [:],
            scanBytes: [derivedData: 500, archives: 200]
        )

        XCTAssertEqual(pending, [derivedData, archives, unsized])
    }

    func testKnownBytesPrefersLoadedMetadataThenScanSize() {
        let loaded = [derivedData: metadata(bytes: 700)]
        let scanBytes: [URL: Int64] = [derivedData: 500, archives: 200]

        XCTAssertEqual(DetailMetadataLoader.knownBytes(for: derivedData, loaded: loaded, scanBytes: scanBytes), 700)
        XCTAssertEqual(DetailMetadataLoader.knownBytes(for: archives, loaded: loaded, scanBytes: scanBytes), 200)
        XCTAssertNil(DetailMetadataLoader.knownBytes(for: unsized, loaded: loaded, scanBytes: scanBytes))
        XCTAssertEqual(
            DetailMetadataLoader.knownBytesByURL(
                for: [derivedData, archives, unsized],
                loaded: loaded,
                scanBytes: scanBytes
            ),
            [derivedData: 700, archives: 200]
        )
    }

    func testBatchesLoadEveryURLOnceWithBoundedConcurrency() async {
        let urls = (0..<12).map { URL(filePath: "/tmp/detail-loader/\($0)") }
        let tracker = ConcurrencyTracker()

        var delivered: [URL: DetailLoadedItem] = [:]
        var batchCount = 0
        let stream = DetailMetadataLoader.batches(for: urls, maxConcurrency: 3, flushInterval: .milliseconds(5)) { _ in
            tracker.enter()
            Thread.sleep(forTimeInterval: 0.01)
            tracker.leave()
            return DetailLoadedItem(metadata: Self.metadataFixture(bytes: 1), isOpenable: false)
        }
        for await batch in stream {
            XCTAssertTrue(Set(batch.keys).isDisjoint(with: delivered.keys), "Each URL is delivered once")
            delivered.merge(batch, uniquingKeysWith: { _, new in new })
            batchCount += 1
        }

        XCTAssertEqual(Set(delivered.keys), Set(urls))
        XCTAssertEqual(tracker.loadCount, urls.count)
        XCTAssertLessThanOrEqual(tracker.maxConcurrent, 3)
        XCTAssertGreaterThan(batchCount, 1, "Results stream in batches instead of one final merge")
    }

    func testBatchesFlushFinishedRowsWhileASlowRowIsStillLoading() async {
        let fast = URL(filePath: "/tmp/detail-loader/fast")
        let slow = URL(filePath: "/tmp/detail-loader/slow")
        let stream = DetailMetadataLoader.batches(for: [fast, slow], flushInterval: .milliseconds(10)) { url in
            if url == slow { Thread.sleep(forTimeInterval: 0.3) }
            return DetailLoadedItem(metadata: Self.metadataFixture(bytes: 1), isOpenable: url == slow)
        }

        var batches: [[URL: DetailLoadedItem]] = []
        for await batch in stream {
            batches.append(batch)
        }

        XCTAssertEqual(batches.first.map { Set($0.keys) }, [fast])
        XCTAssertEqual(batches.last?[slow]?.isOpenable, true)
    }

    func testBatchesFinishImmediatelyForNoURLs() async {
        var batchCount = 0
        for await _ in DetailMetadataLoader.batches(for: [], load: { _ in
            XCTFail("Nothing to load")
            return DetailLoadedItem(metadata: Self.metadataFixture(bytes: 0), isOpenable: false)
        }) {
            batchCount += 1
        }

        XCTAssertEqual(batchCount, 0)
    }

    func testLoadedItemUsesScanSizeAndProbesChildren() throws {
        let root = try temporaryDirectory()
        let folder = root.appending(path: "Build", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 4_096).write(to: folder.appending(path: "product.o"))

        let item = DetailLoadedItem.load(
            for: folder,
            precomputedBytes: 42,
            findingKind: .xcodeArtifacts,
            includingHiddenFiles: false
        )
        let missing = DetailLoadedItem.load(
            for: root.appending(path: "gone"),
            precomputedBytes: 42,
            findingKind: .xcodeArtifacts,
            includingHiddenFiles: false
        )

        XCTAssertEqual(item.metadata.bytes, 42, "Scan-time size is reused instead of re-measuring the folder")
        XCTAssertTrue(item.isOpenable)
        XCTAssertFalse(missing.metadata.exists)
        XCTAssertFalse(missing.isOpenable)
    }

    private func metadata(bytes: Int64, exists: Bool = true) -> DetailFileMetadata {
        Self.metadataFixture(bytes: bytes, exists: exists)
    }

    private static func metadataFixture(bytes: Int64, exists: Bool = true) -> DetailFileMetadata {
        DetailFileMetadata(exists: exists, bytes: bytes, modifiedAt: nil, displayName: nil, parentDisplayName: nil)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

/// Counts concurrent and total loads across the loader's worker tasks.
private final class ConcurrencyTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private var peak = 0
    private var loads = 0

    var maxConcurrent: Int { lock.withLock { peak } }
    var loadCount: Int { lock.withLock { loads } }

    func enter() {
        lock.withLock {
            current += 1
            loads += 1
            peak = max(peak, current)
        }
    }

    func leave() {
        lock.withLock { current -= 1 }
    }
}
