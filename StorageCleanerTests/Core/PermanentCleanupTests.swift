import Foundation
import XCTest
@testable import StorageCleaner

/// Covers the "delete regenerable content immediately, trash everything else" pipeline:
/// `RegenerableContentPolicy`, `CleanupMethodResolver`, `PermanentItemRemover`,
/// `CleanupRootGuard`, and how `FileManagerCleanupService` routes items between them.
final class PermanentCleanupTests: XCTestCase {
    private var root: URL!
    private let home = UserHomeDirectory.url

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        makeTreeWritable(root)
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - RegenerableContentPolicy

    func testKnownCacheAndBuildRootsAreRegenerable() {
        let regenerable = [
            "Library/Developer/Xcode/DerivedData",
            "Library/Developer/Xcode/DerivedData/App-abc",
            "Library/Caches/Homebrew",
            "Library/Caches/org.swift.swiftpm",
            ".npm/_cacache",
            ".cargo/registry",
            ".cargo/git/checkouts/serde-1a2b3c/4d5e6f7",
            "go/pkg/mod/github.com/x/y@v1.0.0",
            "Library/Caches/go-build",
            ".gradle/caches",
            ".pub-cache/hosted",
            "Library/Developer/Xcode/iOS DeviceSupport",
            "Library/Developer/Xcode/iOS DeviceSupport/17.0 (21A329)",
            "Library/Caches/ms-playwright",
            "Library/Application Support/Code/CachedData",
            "Library/Developer/Xcode/UserData/Previews"
        ]
        for path in regenerable {
            XCTAssertTrue(
                RegenerableContentPolicy.isRegenerable(home.appending(path: path)),
                "\(path) should be regenerable"
            )
        }
    }

    func testUserDataToolchainsAndContainerRootsAreNotRegenerable() {
        let keep = [
            "Library/Caches",
            "Library/Developer/Xcode/Archives/2026-01-01/App.xcarchive",
            ".m2/repository",
            ".pub-cache/bin",
            ".pyenv/versions/3.12.1",
            ".ollama/models",
            "Library/Application Support/SomeApp",
            "Documents/report.pdf",
            ".bun/install/global"
        ]
        for path in keep {
            XCTAssertFalse(
                RegenerableContentPolicy.isRegenerable(home.appending(path: path)),
                "\(path) must not be regenerable"
            )
        }
    }

    func testProjectArtifactsRequireTheirBuildManifest() throws {
        let nodeProject = try makeDirectory("web")
        try Data("{}".utf8).write(to: nodeProject.appending(path: "package.json"))
        let nodeModules = try makeDirectory("web/node_modules")
        let strayBuild = try makeDirectory("web/build")
        let scriptsBuild = try makeDirectory("web/scripts/build")

        let rustProject = try makeDirectory("crate")
        try Data().write(to: rustProject.appending(path: "Cargo.toml"))
        let target = try makeDirectory("crate/target")

        let dotnetProject = try makeDirectory("api")
        try Data().write(to: dotnetProject.appending(path: "Api.csproj"))
        let obj = try makeDirectory("api/obj")

        let orphanNodeModules = try makeDirectory("loose/node_modules")

        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(nodeModules))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(target))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(obj))
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(strayBuild), "Node `build` may hold scripts")
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(scriptsBuild))
        XCTAssertFalse(RegenerableContentPolicy.isRegenerable(orphanNodeModules), "No manifest, no proof")
    }

    func testBytecodeCachesAreRegenerableAnywhere() throws {
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(try makeDirectory("tool/__pycache__")))
        XCTAssertTrue(RegenerableContentPolicy.isRegenerable(try makeDirectory("tool/.pytest_cache")))
    }

    func testEditorUserStateIsNeverTreatedAsCache() {
        let protectedPaths = [
            "Library/Application Support/Code/User",
            "Library/Application Support/Cursor/User/settings.json",
            "Library/Application Support/Claude/Partitions",
            "Library/Application Support/Claude/Local Storage",
            "Library/Application Support/Postman/Partitions",
            "Library/Application Support/Antigravity/User"
        ]
        for path in protectedPaths {
            XCTAssertFalse(RegenerableContentPolicy.isRegenerable(home.appending(path: path)), path)
        }
    }

    func testExpandedDeveloperAndEditorCachesAreRegenerable() {
        let cachePaths = [
            ".yarn/berry/metadata",
            "Library/Caches/pnpm",
            ".local/share/pnpm/store",
            ".pnpm-store",
            ".cache/firebase",
            ".cache/node",
            ".android/cache",
            "Library/Logs/CoreSimulator",
            "Library/Caches/com.apple.amp.itmstransporter",
            "Library/Application Support/Claude/Cache.noindex",
            "Library/Application Support/Antigravity/GraphiteDawnCache",
            "Library/Application Support/Postman/Code Cache"
        ]
        for path in cachePaths {
            XCTAssertTrue(RegenerableContentPolicy.isRegenerable(home.appending(path: path)), path)
        }
    }

    /// Tool caches are excluded from orphan detection but must stay removable; only macOS-owned
    /// names are protected. Regression: Homebrew / SwiftPM / Composer caches used to be refused.
    func testDeveloperToolCachesAreNotProtectedByMacOSPolicy() {
        for name in ["Homebrew", "org.swift.swiftpm", "composer", "ms-playwright", "CocoaPods"] {
            let url = SystemJunkPaths.caches.appending(path: name, directoryHint: .isDirectory)
            XCTAssertFalse(SystemJunkProtectionPolicy.protects(url), "\(name) must be cleanable")
            XCTAssertFalse(SystemJunkPaths.reservedSupportDirectoryNames.contains(name))
        }
        XCTAssertTrue(SystemJunkPaths.knownToolDirectoryNames.contains("ms-playwright"))
        XCTAssertTrue(SystemJunkPaths.knownToolDirectoryNames.contains("go-build"))
    }

    // MARK: - CleanupMethodResolver

    func testResolverDeletesRegenerableItemsOnlyWhenPreferenceIsOn() {
        let cache = home.appending(path: "Library/Caches/Homebrew")
        let enabled = CleanupMethodResolver(deletesRegenerableItemsPermanently: { true })
        let disabled = CleanupMethodResolver(deletesRegenerableItemsPermanently: { false })

        XCTAssertEqual(enabled.method(for: cache), .deletePermanently)
        XCTAssertEqual(disabled.method(for: cache), .moveToTrash)
        XCTAssertEqual(enabled.method(for: home.appending(path: "Movies/demo.mov")), .moveToTrash)
    }

    func testItemsAlreadyInTrashAreAlwaysDeletedPermanently() {
        let disabled = CleanupMethodResolver(deletesRegenerableItemsPermanently: { false })
        let trash = home.appending(path: ".Trash", directoryHint: .isDirectory)

        XCTAssertEqual(disabled.method(for: trash), .deletePermanently)
        XCTAssertEqual(disabled.method(for: trash.appending(path: "old.zip")), .deletePermanently)
    }

    func testPlanSplitsItemsAndBytesByMethod() {
        let regenerable = URL(fileURLWithPath: "/tmp/cache")
        let userFile = URL(fileURLWithPath: "/tmp/video.mov")
        let resolver = CleanupMethodResolver(
            deletesRegenerableItemsPermanently: { true },
            isRegenerable: { $0 == regenerable }
        )

        let plan = resolver.plan(for: [regenerable, userFile], bytesByURL: [regenerable: 300, userFile: 700])

        XCTAssertNil(plan.uniformMethod)
        XCTAssertEqual(plan.bytes(using: .deletePermanently), 300)
        XCTAssertEqual(plan.bytes(using: .moveToTrash), 700)
        XCTAssertEqual(plan.itemCount(using: .deletePermanently), 1)
        XCTAssertEqual(plan.method(for: userFile), .moveToTrash)
        XCTAssertEqual(plan.totalBytes, 1_000)
    }

    func testPlanCopyDescribesWhatWillHappen() {
        let url = URL(fileURLWithPath: "/tmp/a")
        let deletePlan = CleanupPlan(entries: [.init(url: url, bytes: 1, method: .deletePermanently)])
        let trashPlan = CleanupPlan(entries: [.init(url: url, bytes: 1, method: .moveToTrash)])

        XCTAssertEqual(CleanupPlanCopy(plan: deletePlan, itemCount: 1).confirmTitle, "Delete Now")
        XCTAssertEqual(CleanupPlanCopy(plan: trashPlan, itemCount: 2).title, "Move 2 items to Trash")
        XCTAssertEqual(CleanupPlanCopy(plan: nil, itemCount: 3).confirmTitle, "Clean Up")
    }

    // MARK: - PermanentItemRemover

    func testRemoverDeletesReadOnlyTreesLikeGoModuleCache() throws {
        let module = try makeDirectory("mod/github.com/x/y@v1.0.0")
        let nested = try makeDirectory("mod/github.com/x/y@v1.0.0/internal")
        try Data(repeating: 1, count: 1_024).write(to: nested.appending(path: "file.go"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: nested.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: module.path)

        XCTAssertEqual(try PermanentItemRemover.remove(module), .removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: module.path))
    }

    func testRemoverReportsAlreadyMissingItems() throws {
        XCTAssertEqual(try PermanentItemRemover.remove(root.appending(path: "gone")), .alreadyMissing)
    }

    // MARK: - CleanupRootGuard

    func testGuardRefusesEssentialFoldersAndTheirAncestors() {
        for path in ["", "Desktop", "Downloads", "Documents", "Library", "Library/Caches", ".Trash"] {
            XCTAssertTrue(CleanupRootGuard.refuses(home.appending(path: path)), "~/\(path) must be refused")
        }
        XCTAssertTrue(CleanupRootGuard.refuses(URL(fileURLWithPath: "/Users")))
        XCTAssertTrue(CleanupRootGuard.refuses(URL(fileURLWithPath: "/Volumes/Backup")))
        XCTAssertFalse(CleanupRootGuard.refuses(home.appending(path: "Downloads/installer.dmg")))
        XCTAssertFalse(CleanupRootGuard.refuses(home.appending(path: "Library/Caches/Homebrew")))
    }

    // MARK: - FileManagerCleanupService routing

    func testServiceDeletesRegenerableItemsWithoutTouchingTheTrash() async throws {
        let cache = try makeDirectory("cache")
        try Data(repeating: 1, count: 4_096).write(to: cache.appending(path: "blob"))
        let mover = RecordingTrashMover()
        let service = FileManagerCleanupService(
            trashMover: mover,
            methodResolver: CleanupMethodResolver(
                deletesRegenerableItemsPermanently: { true },
                isRegenerable: { $0.lastPathComponent == "cache" }
            )
        )

        let result = await service.delete(urls: [cache])

        XCTAssertTrue(result.succeeded)
        XCTAssertTrue(mover.movedURLs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(result.deletedItems.first?.method, .deletePermanently)
        XCTAssertGreaterThanOrEqual(result.bytesReclaimed(using: .deletePermanently), 4_096)
        XCTAssertEqual(result.bytesReclaimed(using: .moveToTrash), 0)
    }

    func testServiceSendsOnlyNonRegenerableItemsToTheTrash() async throws {
        let cache = try makeDirectory("cache")
        let document = root.appending(path: "notes.txt")
        try Data("keep me restorable".utf8).write(to: document)
        let mover = RecordingTrashMover()
        let service = FileManagerCleanupService(
            trashMover: mover,
            methodResolver: CleanupMethodResolver(
                deletesRegenerableItemsPermanently: { true },
                isRegenerable: { $0.lastPathComponent == "cache" }
            )
        )

        let result = await service.delete(urls: [cache, document])

        XCTAssertEqual(mover.movedURLs, [document.standardizedFileURL])
        XCTAssertEqual(result.deletedCount(using: .deletePermanently), 1)
        XCTAssertEqual(result.deletedCount(using: .moveToTrash), 1)
    }

    func testServiceRefusesEssentialFolders() async {
        let mover = RecordingTrashMover()
        let service = FileManagerCleanupService(trashMover: mover)

        let result = await service.delete(urls: [home.appending(path: "Downloads", directoryHint: .isDirectory)])

        XCTAssertEqual(result.deletedCount, 0)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertTrue(mover.movedURLs.isEmpty)
        guard case .essentialLocation = result.failedURLs.first?.1 as? CleanupError else {
            return XCTFail("Expected an essential-location refusal")
        }
    }

    func testNormalizedDeletionKeepsTopmostSelectionsAndSiblings() {
        let parent = URL(fileURLWithPath: "/tmp/a")
        let child = URL(fileURLWithPath: "/tmp/a/b/c")
        let sibling = URL(fileURLWithPath: "/tmp/ab")

        let normalized = FileManagerCleanupService.normalizedDeletionURLs([child, sibling, parent, parent])

        XCTAssertEqual(normalized.map(\.path), ["/tmp/a", "/tmp/ab"])
    }

    // MARK: - CleanupNotice

    func testNoticeSeparatesFreedSpaceFromTrashedSpace() throws {
        let result = CleanupResult(
            deletedURLs: [],
            deletedItems: [
                DeletedItem(
                    originalURL: URL(fileURLWithPath: "/a"),
                    bytesReclaimed: 2_000_000,
                    method: .deletePermanently
                ),
                DeletedItem(originalURL: URL(fileURLWithPath: "/b"), bytesReclaimed: 500_000, method: .moveToTrash)
            ],
            failedURLs: [],
            totalBytesReclaimed: 2_500_000
        )

        let notice = try XCTUnwrap(CleanupNotice(result: result))

        XCTAssertEqual(notice.headline, "Freed \(StorageFormatting.bytes(2_000_000))")
        XCTAssertTrue(notice.detail.contains("Empty the Trash"))
        XCTAssertNil(CleanupNotice(result: .empty))
    }

    // MARK: - Helpers

    private func makeDirectory(_ relativePath: String) throws -> URL {
        let url = root.appending(path: relativePath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testSkippingTheTrashDeletesWhatWouldOtherwiseBeTrashed() async throws {
        let archive = root.appending(path: "App.ipa")
        try Data(count: 4_096).write(to: archive)
        let trashMover = RecordingTrashMover()
        let service = FileManagerCleanupService(trashMover: trashMover)
        XCTAssertEqual(CleanupMethodResolver.live.method(for: archive), .moveToTrash)

        let result = await service.skippingTrash.delete(urls: [archive])

        XCTAssertEqual(result.deletedCount(using: .deletePermanently), 1)
        XCTAssertTrue(trashMover.movedURLs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }

    private func makeTreeWritable(_ url: URL) {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else {
            return
        }
        for case let item as URL in enumerator {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: item.path)
        }
    }
}

private final class RecordingTrashMover: TrashMoving, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URL] = []

    var movedURLs: [URL] {
        lock.withLock { recorded }
    }

    func moveToTrash(_ urls: [URL]) async -> TrashMoveResult {
        lock.withLock { recorded.append(contentsOf: urls.map(\.standardizedFileURL)) }
        return TrashMoveResult(
            destinationBySource: Dictionary(uniqueKeysWithValues: urls.map {
                ($0.standardizedFileURL, URL(fileURLWithPath: "/tmp/trash/\($0.lastPathComponent)"))
            }),
            error: nil
        )
    }
}
