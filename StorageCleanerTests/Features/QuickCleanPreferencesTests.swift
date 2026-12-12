import XCTest
@testable import StorageCleaner

/// The stored Quick Clean selection must survive releases that add options: new safe defaults
/// switch on for existing users, while anything the user turned off stays off.
final class QuickCleanPreferencesTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "QuickCleanPreferencesTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func preferences(
        all: Set<String> = ["a", "b", "new-default", "new-review"],
        defaults defaultIDs: Set<String> = ["a", "new-default"]
    ) -> QuickCleanPreferences {
        QuickCleanPreferences(defaults: defaults, allIDs: all, defaultIDs: defaultIDs)
    }

    func testFirstLaunchUsesDefaults() {
        XCTAssertEqual(preferences().enabledOptionIDs, ["a", "new-default"])
    }

    func testSavedSelectionRoundTripsAndRecordsKnownOptions() {
        let prefs = preferences()
        prefs.setEnabledOptionIDs(["b", "unknown-id"])
        XCTAssertEqual(prefs.enabledOptionIDs, ["b"], "unknown IDs are dropped")
        XCTAssertEqual(defaults.string(forKey: QuickCleanPreferences.knownKey), "a,b,new-default,new-review")
    }

    func testDisablingEverythingIsRespected() {
        let prefs = preferences()
        prefs.setEnabledOptionIDs([])
        XCTAssertTrue(prefs.enabledOptionIDs.isEmpty, "an empty selection must not fall back to defaults")
    }

    func testNewDefaultOptionTurnsOnForUserWhoSavedBeforeItExisted() {
        // Saved while only "a" and "b" existed; the user turned "a" off.
        defaults.set("b", forKey: QuickCleanPreferences.enabledKey)
        defaults.set("a,b", forKey: QuickCleanPreferences.knownKey)

        XCTAssertEqual(preferences().enabledOptionIDs, ["b", "new-default"])
    }

    func testLegacySelectionWithoutKnownListGainsNewDefaultsOnly() {
        defaults.set("xcode-derived", forKey: QuickCleanPreferences.enabledKey)
        let prefs = QuickCleanPreferences(
            defaults: defaults,
            allIDs: CleanupOptionsRegistry.allIDs,
            defaultIDs: CleanupOptionsRegistry.safeByDefaultIDs
        )

        let enabled = prefs.enabledOptionIDs
        XCTAssertTrue(enabled.contains("xcode-derived"))
        XCTAssertFalse(enabled.contains("node-modules"), "a legacy option the user disabled stays off")
        let newSafeIDs = [
            "docker-reclaimable", "project-build-artifacts", "unavailable-simulators", "android-studio-caches"
        ]
        for newID in newSafeIDs {
            XCTAssertTrue(enabled.contains(newID), "\(newID) is new and safe, so it turns on")
        }
        XCTAssertFalse(enabled.contains("project-environments"), "review options never turn on by themselves")
    }

    func testLegacyEmptySelectionMeansDefaults() {
        defaults.set("", forKey: QuickCleanPreferences.enabledKey)
        XCTAssertEqual(preferences().enabledOptionIDs, ["a", "new-default"])
    }

    func testLegacyListCoversEveryOptionThatShippedBefore() {
        XCTAssertTrue(QuickCleanPreferences.legacyOptionIDs.isSubset(of: CleanupOptionsRegistry.allIDs))
    }
}
