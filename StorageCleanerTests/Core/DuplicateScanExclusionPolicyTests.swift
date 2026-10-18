import Foundation
import XCTest
@testable import StorageCleaner

/// The ancestor-set lookup must keep the exact `path == root ||
/// path.hasPrefix(root + "/")` semantics of the old linear scan.
final class DuplicateScanExclusionPolicyTests: XCTestCase {
    private func url(_ path: String) -> URL {
        URL(fileURLWithPath: path)
    }

    func testFilesInsideAnyDetectedProjectAreExcluded() {
        let policy = DuplicateScanExclusionPolicy(projectRoots: [
            url("/Users/me/Desktop/app"),
            url("/Users/me/Documents/work/site")
        ])

        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Desktop/app/assets/logo.png")))
        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Documents/work/site/a/b/c/photo.jpg")))
        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Desktop/app")), "the root itself matches")
    }

    func testSiblingWithSharedNamePrefixIsNotExcluded() {
        let policy = DuplicateScanExclusionPolicy(projectRoots: [url("/Users/me/Desktop/app")])

        XCTAssertFalse(policy.shouldExclude(url("/Users/me/Desktop/app-old/logo.png")))
        XCTAssertFalse(policy.shouldExclude(url("/Users/me/Desktop/logo.png")))
    }

    func testNonStandardizedInputsStillMatch() {
        let policy = DuplicateScanExclusionPolicy(projectRoots: [url("/Users/me/Desktop/./app")])

        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Desktop/other/../app/logo.png")))
    }

    func testProtectedComponentsAndBundleExtensionsAreExcludedWithoutProjects() {
        let policy = DuplicateScanExclusionPolicy(projectRoots: [])

        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Downloads/venv/lib/icon.png")))
        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Downloads/proj/target/out.png")))
        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Downloads/Demo.app/Contents/icon.png")))
        XCTAssertTrue(policy.shouldExclude(url("/Users/me/Desktop/Assets.xcassets/a.imageset/a.png")))
        XCTAssertFalse(policy.shouldExclude(url("/Users/me/Downloads/holiday.v2/photo.png")))
    }
}
