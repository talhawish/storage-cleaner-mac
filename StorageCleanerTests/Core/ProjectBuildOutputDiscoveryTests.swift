import XCTest
@testable import StorageCleaner

final class ProjectBuildOutputDiscoveryTests: XCTestCase {
    private var root: URL!
    private let dayAgo = Date.now.addingTimeInterval(-86_400)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "BuildDiscovery-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ data: Data = Data(count: 4_096), changed: Date? = nil) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: changed ?? dayAgo], ofItemAtPath: url.path)
    }

    private func discover(workingIn directories: [URL] = []) async -> ProjectBuildOutputDiscovery.Inventory {
        await ProjectBuildOutputDiscovery(searchRoots: [root], workingDirectories: { directories }).discover()
    }

    /// A version 2 or 4 index header followed by raw path bytes, which is all the reader looks at.
    private func index(version: UInt8 = 2, tracking path: String) -> Data {
        Data("DIRC".utf8) + Data([0, 0, 0, version, 0, 0, 0, 1]) + Data(path.utf8) + Data([0])
    }

    func testFindsOutputInActiveProjectsAndWorktrees() async throws {
        try write("app/.git/HEAD", Data("ref: refs/heads/main".utf8))
        try write("app/package.json")
        try write("app/node_modules/pkg/index.js")
        try write("app/.claude/worktrees/fix/.git", Data("gitdir: \(root.path)/app/.git/worktrees/fix\n".utf8))
        try write("app/.claude/worktrees/fix/pubspec.yaml")
        try write("app/.claude/worktrees/fix/build/app/outputs/a.apk")

        let inventory = await discover()
        XCTAssertEqual(inventory.regenerable.map(\.title).sorted(), ["app/node_modules", "fix/build"])
    }

    func testCheckoutTouchedRecentlyIsSkippedEntirely() async throws {
        try write("busy/.git/HEAD")
        try write("busy/package.json")
        try write("busy/node_modules/pkg/index.js")
        try write("busy/web/package.json")
        try write("busy/web/.next/cache.bin", changed: .now)
        try write("staged/.git/index", index(tracking: "main.js"), changed: .now)
        try write("staged/package.json")
        try write("staged/node_modules/pkg/index.js")

        let inventory = await discover()

        XCTAssertTrue(inventory.regenerable.isEmpty)
        XCTAssertEqual(inventory.inUseCheckouts.map(\.lastPathComponent), ["busy", "staged"])
    }

    func testCheckoutARunningProcessWorksInIsSkipped() async throws {
        for name in ["served", "idle"] {
            try write("\(name)/.git/HEAD")
            try write("\(name)/package.json")
            try write("\(name)/web/src/main.js")
            try write("\(name)/node_modules/pkg/index.js")
        }

        let inventory = await discover(workingIn: [root.appending(path: "served/web/src")])

        XCTAssertEqual(inventory.regenerable.map(\.title), ["idle/node_modules"])
        XCTAssertEqual(inventory.inUseCheckouts.map(\.lastPathComponent), ["served"])
    }

    func testWorkingDirectoriesIncludeThisProcess() {
        let current = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).normalizedFilesystemPath
        XCTAssertTrue(ProcessWorkingDirectories.current().contains { $0.normalizedFilesystemPath == current })
    }

    func testEditorExtensionsAndAppDataAreToolInstallations() {
        let home = URL(fileURLWithPath: "/Users/dev", isDirectory: true)
        func isTool(_ path: String) -> Bool {
            ProjectDiscoveryTraversalPolicy.isToolInstallation(home.appending(path: path), home: home)
        }
        XCTAssertTrue(isTool(".vscode/extensions/vue/node_modules"))
        XCTAssertTrue(isTool(".config/opencode"))
        XCTAssertTrue(isTool("Library/Application Support/Tool"))
        XCTAssertFalse(isTool("Desktop/app/.claude/worktrees/fix"))
        XCTAssertFalse(isTool("Desktop/app"))
    }

    func testFoldersGitTracksAreNeverOffered() async throws {
        try write("app/.git/index", index(tracking: "node_modules/patched/index.js"))
        try write("app/package.json")
        try write("app/node_modules/patched/index.js")
        try write("packed/.git/index", index(version: 4, tracking: "README"))
        try write("packed/package.json")
        try write("packed/node_modules/pkg/index.js")

        let inventory = await discover()
        XCTAssertTrue(inventory.regenerable.isEmpty, "an index that can't be searched counts as tracked")
    }

    func testReleaseBundlesAreListedSeparately() async throws {
        try write("app/pubspec.yaml")
        try write("app/build/ios/archive/Runner.xcarchive/Info.plist")
        try write("app/build/ios/Release-iphoneos/a.o")

        let inventory = await discover()

        XCTAssertEqual(inventory.releaseBundles.map(\.title), ["app/build/ios/archive/Runner.xcarchive"])
        XCTAssertEqual(inventory.regenerable.map(\.title), ["app/build/ios/Release-iphoneos"])
    }

    func testToolFoldersAreNotSearched() async throws {
        try write(".editor/extensions/vue/package.json")
        try write(".editor/extensions/vue/node_modules/pkg/index.js")
        let inventory = await discover()
        XCTAssertTrue(inventory.regenerable.isEmpty)
    }

    func testQuickCleanOffersBothGroupsOnlyWhenEnabled() async throws {
        try write("app/pubspec.yaml")
        try write("app/build/ios/ipa/app.ipa")
        try write("app/build/ios/Release-iphoneos/a.o")
        let inventory = await discover()
        var sources = QuickCleanSources.none
        sources.buildOutput = { inventory }

        let scan = await QuickCleanScanner(
            enabledIDs: ["active-project-builds", "project-release-bundles"],
            sources: sources
        ).scan()

        XCTAssertEqual(scan.populatedCategories.map(\.id), ["active-project-builds", "project-release-bundles"])
        XCTAssertTrue(CleanupOptionsRegistry.safeByDefaultIDs.isDisjoint(
            with: ["active-project-builds", "project-release-bundles"]
        ))
    }
}
