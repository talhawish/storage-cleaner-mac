import XCTest
@testable import StorageCleaner

/// Build folders are deleted outright, so whatever a rebuild can't bring back must be found first.
final class BuildOutputInspectorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BuildOutput-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, bytes: Int = 4_096) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(count: bytes).write(to: url)
    }

    private func relativePaths(_ urls: [URL]) -> [String] {
        let prefix = root.standardizedFileURL.path + "/"
        return urls.map { $0.standardizedFileURL.path.replacingOccurrences(of: prefix, with: "") }.sorted()
    }

    func testPureBuildOutputIsOneRemovableFolder() throws {
        try write("pubspec.yaml")
        try write("build/app/outputs/flutter-apk/app-release.apk")
        try write("build/firebase_core/intermediates/x.bin")
        try write("build/4f08f3619dbdb4ae9b02b08bb9a8c0f7/kernel.bin")
        try write("build/abc.cache.dill.track.dill")
        let build = root.appending(path: "build")

        XCTAssertTrue(BuildOutputInspector.inspect(build).isFullyRemovable)
        XCTAssertEqual(relativePaths(BuildOutputInspector.inspect(build).removable), ["build"])
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(build))
    }

    func testHandMadeFilesInToolFoldersAreKept() throws {
        try write("pubspec.yaml")
        try write(".dart_tool/package_config.json")
        try write(".dart_tool/hooks_runner/cache.bin")
        try write(".dart_tool/promo-rhymes/voices/line-1.wav")
        let folder = root.appending(path: ".dart_tool")

        let contents = BuildOutputInspector.inspect(folder)

        XCTAssertEqual(relativePaths(contents.unrecognized), [".dart_tool/promo-rhymes"])
        XCTAssertEqual(
            relativePaths(contents.removable),
            [".dart_tool/hooks_runner", ".dart_tool/package_config.json"]
        )
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(folder), "the whole folder may only go to the Trash")
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(folder.appending(path: "promo-rhymes")))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(folder.appending(path: "hooks_runner")))
    }

    func testShippedBuildsAreSplitOutOfTheOutputAroundThem() throws {
        try write("pubspec.yaml")
        try write("build/ios/archive/Runner.xcarchive/dSYMs/Runner.dSYM")
        try write("build/ios/ipa/app.ipa")
        try write("build/ios/Release-iphoneos/Runner.o")
        try write("build/app/intermediates/bundle/intermediary-bundle.aab")
        try write("build/app/outputs/bundle/release/app-release.aab")
        try write("build/app/outputs/logs/manifest.txt")
        let build = root.appending(path: "build")

        let contents = BuildOutputInspector.inspect(build)

        XCTAssertEqual(relativePaths(contents.releaseBundles), [
            "build/app/outputs/bundle/release/app-release.aab",
            "build/ios/archive/Runner.xcarchive",
            "build/ios/ipa/app.ipa"
        ])
        XCTAssertEqual(relativePaths(contents.removable), [
            "build/app/intermediates", "build/app/outputs/logs", "build/ios/Release-iphoneos"
        ])
        for bundle in contents.releaseBundles {
            XCTAssertFalse(RegenerableContentPolicy.isRegenerable(bundle), "\(bundle.path) may only go to the Trash")
        }
        XCTAssertTrue(contents.removable.allSatisfy { RegenerableContentPolicy.isRegenerable($0) })
    }

    func testDerivedDataAndPackageClonesAreRecognizedUnderAnyName() throws {
        try write("out/dd/Build/Intermediates.noindex/x.o")
        try write("mac/.spm/workspace-state.json")
        try write("mac/.spm/checkouts/a/Package.swift")
        try write("mac/.spm/repositories/a/HEAD")
        try write("notes/Build/plan.txt")

        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(root.appending(path: "out/dd")))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(root.appending(path: "mac/.spm")))
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(root.appending(path: "notes")))
    }
}
