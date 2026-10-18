import Foundation
import XCTest
@testable import StorageCleaner

/// Project detection runs on every directory of the Home walk, so nested-path,
/// `package.json`, Composer, and Flutter SDK checks must be gated on the one
/// directory listing already read — without changing what gets detected.
final class ProjectDetectionListingGateTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ relativePath: String, _ text: String = "x", under base: URL? = nil) throws -> URL {
        let url = (base ?? root).appending(path: relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - Marker gating

    func testNestedAndroidMarkersStillDetect() throws {
        let gradle = root.appending(path: "gradle_app", directoryHint: .isDirectory)
        try write("app/build.gradle", under: gradle)
        let manifest = root.appending(path: "manifest_lib", directoryHint: .isDirectory)
        try write("src/main/AndroidManifest.xml", under: manifest)

        XCTAssertEqual(ProjectDetector.detect(at: gradle), .android)
        XCTAssertEqual(ProjectDetector.detect(at: manifest), .android)
    }

    func testFirstComponentPresenceAloneIsNotAMarker() throws {
        try FileManager.default.createDirectory(
            at: root.appending(path: "app/src", directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )

        XCTAssertNil(ProjectDetector.detect(at: root), "an app/ folder without Android markers is not a project")
    }

    /// Proves the gate reads the listing: a nested marker whose first component
    /// is absent from the supplied listing is never stat'ed.
    func testNestedMarkersAreGatedOnTheSuppliedListing() throws {
        try write("app/build.gradle")
        let listingWithoutApp = ProjectDirectoryContents(fileNames: ["README.md"])

        XCTAssertNil(ProjectDetector.detect(at: root, contents: listingWithoutApp))
        XCTAssertTrue(ProjectDirectoryContents(fileNames: ["app"]).containsFirstComponent(of: "app/build.gradle"))
        XCTAssertFalse(listingWithoutApp.containsFirstComponent(of: "app/build.gradle"))
    }

    func testPackageJSONIsReadOnlyWhenListed() throws {
        try write("package.json", #"{"dependencies":{"react-native":"0.74.0"}}"#)

        XCTAssertEqual(ProjectDetector.detect(at: root), .reactNative)
        XCTAssertNil(
            ProjectDetector.detect(at: root, contents: ProjectDirectoryContents(fileNames: ["index.js"])),
            "package.json must not be opened when the listing does not contain it"
        )
    }

    func testComposerDetectionFromJSONOrVendorAutoload() throws {
        let json = root.appending(path: "json", directoryHint: .isDirectory)
        try write("composer.json", "{}", under: json)
        let autoload = root.appending(path: "autoload", directoryHint: .isDirectory)
        try write("vendor/autoload.php", "<?php", under: autoload)
        let bareVendor = root.appending(path: "bare", directoryHint: .isDirectory)
        try write("vendor/lib/readme.txt", under: bareVendor)

        XCTAssertEqual(ProjectDetector.detect(at: json), .php)
        XCTAssertEqual(ProjectDetector.detect(at: autoload), .php)
        XCTAssertNil(ProjectDetector.detect(at: bareVendor), "vendor/ without autoload.php is not Composer")
    }

    // MARK: - Flutter SDK gating

    private func makeFlutterSDK(at sdk: URL, includeDev: Bool = true) throws {
        try write("bin/flutter", "#!/bin/sh", under: sdk)
        try write("packages/flutter/lib/framework.dart", "library flutter;", under: sdk)
        if includeDev {
            try FileManager.default.createDirectory(
                at: sdk.appending(path: "dev", directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
        }
    }

    func testFlutterSDKCheckoutRequiresEveryListedComponent() throws {
        let sdk = root.appending(path: "flutter", directoryHint: .isDirectory)
        try makeFlutterSDK(at: sdk)
        let partial = root.appending(path: "partial", directoryHint: .isDirectory)
        try makeFlutterSDK(at: partial, includeDev: false)

        let sdkContents = try XCTUnwrap(ProjectDetector.directoryContents(at: sdk))
        let partialContents = try XCTUnwrap(ProjectDetector.directoryContents(at: partial))

        XCTAssertTrue(ProjectDiscoveryTraversalPolicy.isFlutterSDKCheckout(
            sdk, contents: sdkContents, fileManager: .default
        ))
        XCTAssertFalse(ProjectDiscoveryTraversalPolicy.isFlutterSDKCheckout(
            partial, contents: partialContents, fileManager: .default
        ))
        XCTAssertFalse(ProjectDiscoveryTraversalPolicy.isFlutterSDKCheckout(
            sdk, contents: ProjectDirectoryContents(fileNames: ["bin", "dev"]), fileManager: .default
        ), "the listing gate must short-circuit before any stat")
    }

    func testComponentDiscoverySkipsFlutterSDKInsideAProject() throws {
        let project = root.appending(path: "tooling", directoryHint: .isDirectory)
        try write("package.json", "{}", under: project)
        try makeFlutterSDK(at: project.appending(path: "sdk/flutter", directoryHint: .isDirectory))
        try write("sdk/flutter/packages/flutter/pubspec.yaml", "name: flutter", under: project)
        try write("tools/cli/Cargo.toml", "[package]", under: project)

        let components = ProjectComponentDiscovery.discover(in: project, rootTechnology: .nodeJS)

        XCTAssertEqual(components.map(\.name), ["cli"])
    }
}
