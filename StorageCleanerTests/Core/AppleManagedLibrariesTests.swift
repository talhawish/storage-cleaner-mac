import XCTest
@testable import StorageCleaner

final class AppleManagedLibrariesTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    func testRecognizesOnlyTheLibraryFoldersThemselves() {
        let libraries = [
            "Music", "Movies/TV", "Library/Mail", "Library/Mobile Documents",
            "Library/com.apple.bluetoothuser", "Pictures/Photos Library.photoslibrary",
            "Movies/iMovie Library.imovielibrary", "Movies/iMovie Theater.theater", "Work/Old.PhotosLibrary"
        ]
        for path in libraries {
            XCTAssertTrue(AppleManagedLibraries.isLibrary(home.appending(path: path), home: home), path)
        }
        let others = [
            "Movies", "Pictures", "Projects/Music", "Movies/Exports/TV", "Projects/Mail",
            "Library/Developer", "Library/Caches", "Library/Application Support", "Library/pnpm",
            "Projects/com.apple.sample", "Projects/home.theater.app", "Projects/theater"
        ]
        for path in others {
            XCTAssertFalse(AppleManagedLibraries.isLibrary(home.appending(path: path), home: home), path)
        }
    }

    /// macOS asks the user about each app's container a scan opens, so the live scan must rule
    /// them out by path alone.
    func testLiveScansRuleOutOtherAppsContainersByPath() {
        let container = DependencyPaths.SystemJunk.containers.appending(path: "com.orphan.primary")
        let eligibility = SystemJunkCleanupEligibility(canDelete: { _ in true })

        XCTAssertFalse(eligibility.contains(container))
        for root in SystemJunkProtectionPolicy.protectedRoots {
            XCTAssertTrue(DependencyPaths.StorageInventory.excludedModelRoots.contains(root), root.path)
        }
    }

    func testProjectSearchSkipsTheLibraries() {
        let library = UserHomeDirectory.url.appending(path: "Music")
        XCTAssertTrue(ProjectDiscoveryTraversalPolicy.shouldSkipHomeSearch(at: library))
        XCTAssertFalse(
            ProjectDiscoveryTraversalPolicy.shouldSkipHomeSearch(at: UserHomeDirectory.url.appending(path: "Movies"))
        )
    }

    /// A folder that can't be read stands in for one macOS protects: the walk must not open it, so
    /// it reports nothing as unreadable.
    func testHomeDiscoveryNeverOpensTheLibraries() async throws {
        let library = home.appending(path: "Music", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: library.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: library.path)
        }

        let policy = HomeStorageDiscoveryPolicy(
            root: home,
            excludedFolderRoots: [],
            excludedModelRoots: [],
            minimumFolderBytes: 1,
            minimumModelBytes: 1,
            maximumFolderCandidates: 10,
            maximumModelCandidates: 10
        )
        let result = await HomeStorageDiscoveryCache(policy: policy).discover().result

        XCTAssertEqual(result.unreadableItemCount, 0)
        XCTAssertTrue(result.largeFolders.isEmpty)
    }

    func testDuplicateFinderDoesNotLookForProjectsInAPhotoLibrary() throws {
        let library = home.appending(path: "Photos Library.photoslibrary", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: library.appending(path: "package.json"))

        XCTAssertTrue(DuplicateProjectRootDetector().detect(in: [home]).isEmpty)
    }
}
