import Foundation
import XCTest
@testable import StorageCleaner

final class FileSystemPermissionServiceTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    @MainActor
    func testOutsideTheSandboxNoFolderHasToBePicked() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        let applications = home.appending(path: "Applications", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        let store = InMemoryBookmarkDataStore()
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: nil),
            homeDirectory: home,
            isSandboxed: false
        )

        XCTAssertTrue(service.currentStatuses().allSatisfy { $0.state == .accessible })
        XCTAssertTrue(service.requestHomeFolderAccess())
        XCTAssertNotNil(service.beginHomeFolderAccess())
        XCTAssertNotNil(service.beginApplicationsFolderAccess(for: applications))
        XCTAssertNil(
            service.beginApplicationsFolderAccess(for: temporaryDirectory),
            "Only the known Applications folders are supported"
        )
    }

    @MainActor
    func testInTheSandboxAFolderHasToBePicked() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try createStandardHomeFolders(at: home)
        let service = FileSystemPermissionService(
            bookmarkStore: InMemoryBookmarkDataStore(),
            picker: FixedHomeFolderPicker(selectedURL: nil),
            homeDirectory: home,
            isSandboxed: true
        )

        XCTAssertEqual(service.currentStatuses().first?.state, .denied)
        XCTAssertFalse(service.requestHomeFolderAccess())
        XCTAssertNil(service.beginHomeFolderAccess())
    }

    @MainActor
    func testStoresHomeChildBookmarks() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try createStandardHomeFolders(at: home)
        let store = InMemoryBookmarkDataStore()
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        XCTAssertTrue(service.requestHomeFolderAccess())
        XCTAssertEqual(service.currentStatuses().first?.state, .accessible)
    }

    @MainActor
    func testStoresAndResolvesApplicationsBookmark() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        let applications = home.appending(path: "Applications", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        let store = InMemoryBookmarkDataStore()
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            applicationsPicker: FixedApplicationsFolderPicker(selectedURL: applications),
            homeDirectory: home,
            isSandboxed: true
        )

        XCTAssertTrue(service.requestApplicationsFolderAccess(for: applications))
        XCTAssertNotNil(
            store.data(forKey: "ApplicationsFolderSecurityScopedBookmark.\(applications.path)")
        )
        let access = service.beginApplicationsFolderAccess(for: applications)
        XCTAssertNotNil(access)
        access?.stop()
    }

    @MainActor
    func testRejectsApplicationsSelectionOutsideRequestedRoot() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        let applications = home.appending(path: "Applications", directoryHint: .isDirectory)
        let otherFolder = temporaryDirectory.appending(path: "Other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
        let store = InMemoryBookmarkDataStore()
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            applicationsPicker: FixedApplicationsFolderPicker(selectedURL: otherFolder),
            homeDirectory: home,
            isSandboxed: true
        )

        XCTAssertFalse(service.requestApplicationsFolderAccess(for: applications))
        XCTAssertNil(
            store.data(forKey: "ApplicationsFolderSecurityScopedBookmark.\(applications.path)")
        )
    }

    func testAcceptsHomeOnlyBookmark() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let store = InMemoryBookmarkDataStore()
        let homeBookmark = try home.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        store.set(homeBookmark, forKey: "HomeFolderSecurityScopedBookmark")
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        XCTAssertEqual(service.currentStatuses().first?.state, .accessible)
        let access = service.beginHomeFolderAccess()
        XCTAssertNotNil(access)
        access?.stop()
    }

    func testHomeOnlyBookmarkDoesNotCreateChildBookmarks() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try createStandardHomeFolders(at: home)
        let store = InMemoryBookmarkDataStore()
        let homeBookmark = try home.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        store.set(homeBookmark, forKey: "HomeFolderSecurityScopedBookmark")
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        let access = service.beginHomeFolderAccess()
        access?.stop()

        XCTAssertNotNil(access)
        XCTAssertNil(store.data(forKey: "HomeFolderSecurityScopedBookmark.Desktop"))
        XCTAssertNil(store.data(forKey: "HomeFolderSecurityScopedBookmark.Downloads"))
        XCTAssertNil(store.data(forKey: "HomeFolderSecurityScopedBookmark.Library"))
    }

    func testCurrentStatusesReportsExistingChildrenAccessibleThroughHomeBookmark() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try createStandardHomeFolders(at: home)
        let store = InMemoryBookmarkDataStore()
        let homeBookmark = try home.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        store.set(homeBookmark, forKey: "HomeFolderSecurityScopedBookmark")
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        let statuses = service.currentStatuses()

        XCTAssertEqual(statuses.first(where: { $0.scope == .home })?.state, .accessible)
        XCTAssertEqual(statuses.first(where: { $0.scope == .desktop })?.state, .accessible)
        XCTAssertEqual(statuses.first(where: { $0.scope == .downloads })?.state, .accessible)
        XCTAssertNil(store.data(forKey: "HomeFolderSecurityScopedBookmark.Desktop"))
        XCTAssertNil(store.data(forKey: "HomeFolderSecurityScopedBookmark.Downloads"))
    }

    func testCurrentStatusesTreatsHomeBookmarkAsAuthorityWhenChildBookmarkIsStale() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try createStandardHomeFolders(at: home)
        let staleDesktop = temporaryDirectory.appending(path: "old-desktop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staleDesktop, withIntermediateDirectories: true)
        let store = InMemoryBookmarkDataStore()
        let homeBookmark = try home.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let staleChildBookmark = try staleDesktop.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        store.set(homeBookmark, forKey: "HomeFolderSecurityScopedBookmark")
        store.set(staleChildBookmark, forKey: "HomeFolderSecurityScopedBookmark.Desktop")
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        let statuses = service.currentStatuses()

        XCTAssertEqual(statuses.first(where: { $0.scope == .home })?.state, .accessible)
        XCTAssertEqual(statuses.first(where: { $0.scope == .desktop })?.state, .accessible)
        XCTAssertFalse(statuses.contains { $0.state == .denied })
    }

    func testStaleBookmarkIsDetectedViaDirectoryProbe() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let store = InMemoryBookmarkDataStore()
        let homeBookmark = try home.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        store.set(homeBookmark, forKey: "HomeFolderSecurityScopedBookmark")
        let service = FileSystemPermissionService(
            bookmarkStore: store,
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        // Sanity check: access works when directory is readable.
        XCTAssertNotNil(service.beginHomeFolderAccess())

        // Revoke access by making the directory unreadable.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path) }

        // beginHomeFolderAccess must detect the denial and return nil.
        XCTAssertNil(service.beginHomeFolderAccess())

        // Stale bookmarks must be cleaned up.
        XCTAssertNil(store.data(forKey: "HomeFolderSecurityScopedBookmark"))
    }

    @MainActor
    func testRequestSucceedsWhenStandardChildFoldersAreMissing() throws {
        let home = temporaryDirectory.appending(path: "home", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let service = FileSystemPermissionService(
            bookmarkStore: InMemoryBookmarkDataStore(),
            picker: FixedHomeFolderPicker(selectedURL: home),
            homeDirectory: home,
            isSandboxed: true
        )

        XCTAssertTrue(service.requestHomeFolderAccess())
        XCTAssertEqual(service.currentStatuses().first?.state, .accessible)
    }

    private func createStandardHomeFolders(at home: URL) throws {
        for relativePath in ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Library", ".Trash"] {
            try FileManager.default.createDirectory(
                at: home.appending(path: relativePath, directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
        }
    }
}

private struct FixedHomeFolderPicker: HomeFolderPicking {
    let selectedURL: URL?

    @MainActor
    func pickHomeFolder(defaultURL: URL) -> URL? {
        selectedURL
    }
}

private struct FixedApplicationsFolderPicker: ApplicationsFolderPicking {
    let selectedURL: URL?

    @MainActor
    func pickApplicationsFolder(defaultURL: URL) -> URL? {
        selectedURL
    }
}

private final class InMemoryBookmarkDataStore: @unchecked Sendable, BookmarkDataStoring {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func data(forKey key: String) -> Data? {
        lock.withLock {
            values[key]
        }
    }

    func set(_ value: Data, forKey key: String) {
        lock.withLock {
            values[key] = value
        }
    }

    func removeObject(forKey key: String) {
        _ = lock.withLock {
            values.removeValue(forKey: key)
        }
    }
}
