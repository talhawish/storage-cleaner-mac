import Foundation
import XCTest
@testable import StorageCleaner

/// Large Photos / Large Videos feed the Large Files screen, so they share its
/// collection floor and keep the largest files when the 2,000-file cap binds.
final class LargeMediaScannerFloorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, bytes: Int) throws {
        try Data(count: bytes).write(to: root.appending(path: name))
    }

    func testLargePhotosExcludeImagesBelowTheFloor() async throws {
        try write("thumbnail.jpg", bytes: 4_000)
        try write("raw-export.png", bytes: 60_000)
        try write("notes.txt", bytes: 90_000)

        let scanner = LargePhotoScanner(roots: [root], minimumBytes: 50_000, collector: FileSystemCollector())
        let result = await scanner.scan()

        XCTAssertEqual(result.finding?.filePaths.map(\.lastPathComponent), ["raw-export.png"])
    }

    func testLargeVideosExcludeClipsBelowTheFloor() async throws {
        try write("short.mov", bytes: 4_000)
        try write("keynote.mp4", bytes: 60_000)

        let scanner = LargeVideoScanner(roots: [root], minimumBytes: 50_000, collector: FileSystemCollector())
        let result = await scanner.scan()

        XCTAssertEqual(result.finding?.filePaths.map(\.lastPathComponent), ["keynote.mp4"])
    }

    func testDefaultFloorMatchesLargeFilesCollectionFloor() async throws {
        // Two blocks under the floor so the allocated (block-rounded) size stays below it.
        let justBelowFloor = Int(LargeFileThreshold.collectionFloor.bytes) - 8_192
        try write("almost.jpg", bytes: justBelowFloor)
        try write("almost.mov", bytes: justBelowFloor)

        let photos = await LargePhotoScanner(roots: [root], collector: FileSystemCollector()).scan()
        let videos = await LargeVideoScanner(roots: [root], collector: FileSystemCollector()).scan()

        XCTAssertNil(photos.finding)
        XCTAssertNil(videos.finding)
    }

    /// With the snapshot cache, largest-first retention means the cap can never
    /// drop the biggest photo in favor of whichever was enumerated first.
    func testLargePhotosRetainLargestThroughTheSharedSnapshot() async throws {
        try write("big.heic", bytes: 80_000)
        try write("mid.heic", bytes: 70_000)

        let cache = DirectorySnapshotCache()
        await cache.beginScan()
        let result = await LargePhotoScanner(
            roots: [root],
            minimumBytes: 50_000,
            collector: SnapshotTraversal(cache: cache)
        ).scan()

        XCTAssertEqual(Set(result.finding?.filePaths.map(\.lastPathComponent) ?? []), ["big.heic", "mid.heic"])
        XCTAssertEqual(result.finding?.safety, .review)
    }

    /// Regression: Large Files used to claim videos and photos too, so the Large Files screen
    /// listed every large video twice and the reclaimable total counted it twice. Each large
    /// file must now belong to exactly one of the three kinds.
    func testLargeFileKindsPartitionFilesWithoutOverlap() async throws {
        try write("demo.mov", bytes: 60_000)
        try write("export.png", bytes: 60_000)
        try write("backup.zip", bytes: 60_000)

        let collector = FileSystemCollector()
        let files = await LargeFileScanner(roots: [root], minimumBytes: 50_000, collector: collector).scan()
        let videos = await LargeVideoScanner(roots: [root], minimumBytes: 50_000, collector: collector).scan()
        let photos = await LargePhotoScanner(roots: [root], minimumBytes: 50_000, collector: collector).scan()

        XCTAssertEqual(files.finding?.filePaths.map(\.lastPathComponent), ["backup.zip"])
        XCTAssertEqual(videos.finding?.filePaths.map(\.lastPathComponent), ["demo.mov"])
        XCTAssertEqual(photos.finding?.filePaths.map(\.lastPathComponent), ["export.png"])
    }

    /// Large videos and photos now cover the same folders as Large Files, so they must honor the
    /// same safety policy: nothing hidden or inside generated/system folders.
    func testLargeMediaSkipsHiddenAndGeneratedFolders() async throws {
        let build = root.appending(path: "build", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try Data(count: 60_000).write(to: build.appending(path: "render.mp4"))
        try write(".hidden.mov", bytes: 60_000)
        try write("keep.mov", bytes: 60_000)

        let scanner = LargeVideoScanner(roots: [root], minimumBytes: 50_000, collector: FileSystemCollector())
        let videos = await scanner.scan()

        XCTAssertEqual(videos.finding?.filePaths.map(\.lastPathComponent), ["keep.mov"])
    }
}
