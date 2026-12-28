import XCTest
@testable import StorageCleaner

final class RunningAppCachesTests: XCTestCase {
    private let derivedData = DependencyPaths.Apple.derivedData
    private let gradle = DependencyPaths.home(".gradle/caches")
    private let chrome = DependencyPaths.home("Library/Caches/Google/Chrome")
    private let npm = DependencyPaths.home(".npm")

    private func holders(_ urls: [URL], _ apps: (id: String, name: String)...) -> [URL: String] {
        RunningAppCaches.holders(
            of: urls,
            runningApps: apps.map { .init(bundleIdentifier: $0.id, name: $0.name) }
        )
    }

    func testAnOpenAppHoldsItsOwnCachesOnly() {
        let urls = [derivedData, gradle, chrome, npm]

        XCTAssertEqual(holders(urls, ("com.apple.dt.Xcode", "Xcode")), [derivedData: "Xcode"])
        XCTAssertEqual(holders(urls, ("com.google.android.studio", "Android Studio")), [gradle: "Android Studio"])
        XCTAssertEqual(holders(urls, ("com.google.Chrome", "Google Chrome")), [chrome: "Google Chrome"])
        XCTAssertEqual(holders(urls, ("com.apple.finder", "Finder")), [:])
        XCTAssertEqual(holders(urls), [:])
    }

    func testFoldersInsideAnOwnedFolderAreHeldToo() {
        let project = derivedData.appending(path: "MyApp-abc")

        XCTAssertEqual(holders([project], ("com.apple.dt.Xcode", "Xcode")), [project: "Xcode"])
    }

    func testAFamilyMatchesByIdentifierComponentNotByPrefixAlone() {
        XCTAssertEqual(holders([gradle], ("com.jetbrains.intellij", "IntelliJ IDEA")), [gradle: "IntelliJ IDEA"])
        XCTAssertEqual(holders([gradle], ("com.jetbrainsfake", "Other")), [:])
    }

    func testEditorsMatchByName() {
        let support = SystemJunkPaths.applicationSupport
        let code = support.appending(path: "Code/CachedData")
        let cursor = support.appending(path: "Cursor/CachedData")

        XCTAssertEqual(
            holders([code, cursor], ("com.microsoft.VSCode", "Visual Studio Code")),
            [code: "Visual Studio Code"]
        )
        XCTAssertEqual(holders([code, cursor], ("com.example.cursor", "Cursor")), [cursor: "Cursor"])
    }

    func testListsOpenApps() {
        XCTAssertFalse(RunningAppCaches.runningApps().contains { $0.bundleIdentifier.isEmpty || $0.name.isEmpty })
    }
}
