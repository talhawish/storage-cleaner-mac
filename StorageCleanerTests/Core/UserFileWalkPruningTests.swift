import Foundation
import XCTest
@testable import StorageCleaner

/// Both user-file walks (`DirectorySnapshotCache` and the direct
/// `FileSystemCollector`) must skip dependency payloads so they neither waste
/// the walk nor exhaust the per-root record cap before real user files.
final class UserFileWalkPruningTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ relativePath: String, bytes: Int = 1_024) throws {
        let url = root.appending(path: relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(count: bytes).write(to: url)
    }

    private func writePrunedPayloads() throws {
        try write("app/node_modules/pkg/logo.png")
        try write("app/node_modules/pkg/nested/deep.mov")
        try write("ios/Pods/Lib/asset.jpg")
        try write("php/vendor/lib/archive.dmg")
        try write("py/venv/lib/site.png")
        try write("xcode/DerivedData/Build/Products/demo.apk")
    }

    func testSnapshotSkipsGeneratedDirectoryContents() async throws {
        try writePrunedPayloads()
        try write("Photos/holiday.png")
        try write("Movies/clip.mov")

        let cache = DirectorySnapshotCache()
        await cache.beginScan()
        let snapshot = await cache.snapshot(of: root)

        XCTAssertEqual(
            Set(snapshot.records.map(\.nameLowercased)),
            ["holiday.png", "clip.mov"],
            "files inside node_modules/Pods/vendor/venv/DerivedData must never be recorded"
        )
        XCTAssertEqual(snapshot.inspectedItemCount, 2, "pruned payloads must not count as inspected")
        XCTAssertFalse(snapshot.truncated)
    }

    /// `build` stays walkable: Android Gradle outputs (`app/build/outputs/apk`)
    /// are exactly what the Android packages scanner looks for.
    func testSnapshotKeepsBuildOutputsForAndroidPackages() async throws {
        try write("android/app/build/outputs/apk/debug/app-debug.apk")

        let cache = DirectorySnapshotCache()
        await cache.beginScan()
        let result = await AndroidPackageScanner(roots: [root], collector: SnapshotTraversal(cache: cache)).scan()

        XCTAssertEqual(result.finding?.filePaths.map(\.lastPathComponent), ["app-debug.apk"])
    }

    func testDirectCollectorPrunesTheSameDirectoriesAsTheSnapshot() async throws {
        try writePrunedPayloads()
        try write("Photos/holiday.png")
        try write("android/app/build/outputs/app.apk")

        let matcher: @Sendable (FileRecord) -> Bool = { _ in true }
        let direct = await FileSystemCollector().collectMatchingFiles(
            at: [root], matching: matcher, limit: 2_000, prioritizeLargest: false
        )
        let cache = DirectorySnapshotCache()
        await cache.beginScan()
        let shared = await SnapshotTraversal(cache: cache).collectMatchingFiles(
            at: [root], matching: matcher, limit: 2_000, prioritizeLargest: false
        )

        XCTAssertEqual(Set(direct.candidates.map(\.url.lastPathComponent)), ["holiday.png", "app.apk"])
        XCTAssertEqual(
            Set(direct.candidates.map(\.url.lastPathComponent)),
            Set(shared.candidates.map(\.url.lastPathComponent))
        )
        XCTAssertEqual(direct.inspectedItemCount, shared.inspectedItemCount)
    }

    /// A pruned name only matters for directories; a loose file that happens
    /// to be called `vendor` is still a user file.
    func testFilesNamedLikePrunedDirectoriesAreStillRecorded() async throws {
        try write("Downloads/vendor")

        let cache = DirectorySnapshotCache()
        await cache.beginScan()
        let snapshot = await cache.snapshot(of: root)

        XCTAssertEqual(snapshot.records.map(\.nameLowercased), ["vendor"])
    }

    /// Path-safety policies extend the shared walk set, so a file can never be
    /// pruned by the walk yet still wanted by a policy (or vice versa drift).
    func testSafetyPoliciesShareTheGeneratedDirectorySource() {
        XCTAssertTrue(
            GeneratedDirectoryNames.dependencyPayloads.isSubset(of: HomeStorageDiscoveryPolicy.generatedDirectoryNames)
        )
        XCTAssertTrue(HomeStorageDiscoveryPolicy.generatedDirectoryNames.contains("build"))
        XCTAssertFalse(GeneratedDirectoryNames.userFileWalkPruned.contains("build"))
        XCTAssertFalse(GeneratedDirectoryNames.userFileWalkPruned.contains("target"))

        let policy = LargeFileSafetyPolicy()
        for name in GeneratedDirectoryNames.userFileWalkPruned {
            let url = URL(fileURLWithPath: "/Volumes/Data/\(name)/payload.zip")
            XCTAssertFalse(policy.isReviewSafeCandidate(url), "Large Files must also reject \(name)")
        }
    }
}
