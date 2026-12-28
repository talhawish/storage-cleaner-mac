import Foundation
import XCTest
@testable import StorageCleaner

/// Regression coverage for the App Store (sandboxed) build, where `simctl runtime list` cannot
/// reach `simdiskimaged`. Before the fix, multi-GB runtimes vanished from the list and every
/// healthy simulator device was labelled "Unavailable · runtime profile not found".
final class EmulatorSandboxFallbackTests: XCTestCase {
    /// Exact output captured from `simctl runtime list -j` running inside the App Sandbox.
    private static let sandboxedRuntimeListOutput = """
    You have not agreed to the Xcode license agreements. Please run 'sudo xcodebuild -license' \
    from within a Terminal window to review and agree to the Xcode and Apple SDKs license.
    An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=409):
    Cannot talk to the service used to manage runtime disk images (simdiskimaged) because its \
    launchd job is not registered or was unloaded
    """

    private static let devicesJSON = """
    {
      "devices" : {
        "com.apple.CoreSimulator.SimRuntime.iOS-27-0" : [
          {
            "availabilityError" : "runtime profile not found using “System” match policy",
            "udid" : "82A745AA-CA4C-4994-B414-38172F79F028",
            "isAvailable" : false,
            "state" : "Shutdown",
            "name" : "iPhone 17 Pro",
            "dataPathSize" : 9070000000
          }
        ]
      }
    }
    """

    private static let registeredRuntime = RegisteredSimulatorRuntime(
        uuid: "36B9103C-7E74-416C-89B7-29260738B1C6",
        runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
        platformIdentifier: "com.apple.platform.iphonesimulator",
        build: "24A434",
        lastUsed: nil,
        payloadURL: URL(fileURLWithPath: "/System/Library/AssetsV2/runtime.asset/AssetData")
    )

    func testSandboxedRuntimeFailureFallsBackToRegistryAsLockedRuntime() async throws {
        let service = makeService(runtimeList: .init(exitCode: 153, output: Self.sandboxedRuntimeListOutput))

        let discovery = await service.discoverWithDiagnostics()

        let runtime = try XCTUnwrap(discovery.images.first { $0.platform == .appleSimulator })
        XCTAssertEqual(runtime.title, "iOS 27.0")
        XCTAssertEqual(runtime.bytes, 8_067_000_161, "Registry runtimes are sized from their payload")
        XCTAssertFalse(runtime.isRemovable, "simctl can't delete runtimes from the sandbox")
        XCTAssertEqual(runtime.lockedReason, EmulatorManagementService.sandboxedRuntimeRemovalHint)
        XCTAssertNil(discovery.failureMessage, "The registry made the inventory reliable again")
    }

    /// simctl succeeds from the sandbox but adds the Xcode-license notice on standard error, which
    /// used to make the device list unreadable and show "simctl couldn't list simulator devices: {".
    func testDevicesAreListedDespiteTheLicenseNotice() async throws {
        let notice = "You have not agreed to the Xcode license agreements. Please run 'sudo xcodebuild -license'."
        for output in [Self.devicesJSON + "\n" + notice, notice + "\n" + Self.devicesJSON] {
            let service = makeService(
                runtimeList: .init(exitCode: 153, output: Self.sandboxedRuntimeListOutput),
                deviceList: output
            )

            let discovery = await service.discoverWithDiagnostics()

            XCTAssertEqual(discovery.images.filter { $0.platform == .simulatorDevices }.map(\.title), ["iPhone 17 Pro"])
            XCTAssertNil(discovery.failureMessage)
        }
        XCTAssertNil(EmulatorManagementService.CommandOutput(exitCode: 0, output: notice).json)
    }

    func testDevicesAreNotFlaggedUnavailableWhenRuntimesCouldNotBeListed() async throws {
        let service = makeService(runtimeList: .init(exitCode: 153, output: Self.sandboxedRuntimeListOutput))

        let discovery = await service.discoverWithDiagnostics()

        let device = try XCTUnwrap(discovery.images.first { $0.platform == .simulatorDevices })
        XCTAssertFalse(device.detail.contains("Unavailable"), device.detail)
        XCTAssertFalse(device.detail.contains("runtime profile not found"), device.detail)
        XCTAssertTrue(device.isRemovable, "Device deletion still works from the sandbox")
    }

    func testDevicesKeepUnavailableFlagWhenSimctlListedRuntimes() async throws {
        let service = makeService(runtimeList: .init(exitCode: 0, output: "{}"))

        let discovery = await service.discoverWithDiagnostics()

        let device = try XCTUnwrap(discovery.images.first { $0.platform == .simulatorDevices })
        XCTAssertTrue(device.detail.contains("Unavailable · runtime profile not found"), device.detail)
    }

    func testFailureMessageExplainsTheCauseWhenRegistryIsEmpty() async {
        let service = makeService(
            runtimeList: .init(exitCode: 153, output: Self.sandboxedRuntimeListOutput),
            registry: []
        )

        let discovery = await service.discoverWithDiagnostics()

        XCTAssertEqual(
            discovery.failureMessage,
            "simctl couldn't list simulator runtimes: Cannot talk to the service used to manage runtime "
                + "disk images (simdiskimaged) because its launchd job is not registered or was unloaded"
        )
    }

    func testFirstMeaningfulLineSkipsLicenseNoticeAndGenericHeader() {
        XCTAssertEqual(
            EmulatorManagementService.firstMeaningfulLine(
                "You have not agreed to the Xcode license.\nHeader:\nReal cause"
            ),
            "Real cause"
        )
        XCTAssertEqual(EmulatorManagementService.firstMeaningfulLine("Only header:"), "Only header:")
        XCTAssertEqual(EmulatorManagementService.firstMeaningfulLine("\n  \n"), "The simulator tool reported an error.")
    }

    func testRegistryParsesCoreSimulatorImagesPlist() throws {
        let lastUsed = Date(timeIntervalSince1970: 1_800_000_000)
        let plist: [String: Any] = [
            "images": [
                [
                    "uuid": "36B9103C-7E74-416C-89B7-29260738B1C6",
                    "lastUsedAt": lastUsed,
                    "path": ["relative": "file:///System/Library/AssetsV2/x.asset/AssetData/"],
                    "runtimeInfo": [
                        "bundleIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
                        "platformIdentifier": "com.apple.platform.iphonesimulator",
                        "build": "24A434"
                    ]
                ],
                ["uuid": "missing-runtime-info"]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)

        let runtimes = SimulatorRuntimeRegistry.parse(data)

        XCTAssertEqual(runtimes, [
            RegisteredSimulatorRuntime(
                uuid: "36B9103C-7E74-416C-89B7-29260738B1C6",
                runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
                platformIdentifier: "com.apple.platform.iphonesimulator",
                build: "24A434",
                lastUsed: lastUsed,
                payloadURL: URL(fileURLWithPath: "/System/Library/AssetsV2/x.asset/AssetData/")
            )
        ])
        XCTAssertEqual(SimulatorRuntimeRegistry.parse(Data("not a plist".utf8)), [])
        XCTAssertEqual(
            SimulatorRuntimeRegistry.read(from: URL(fileURLWithPath: "/nonexistent/images.plist")),
            []
        )
    }

    private func makeService(
        runtimeList: EmulatorManagementService.CommandOutput,
        deviceList: String = devicesJSON,
        registry: [RegisteredSimulatorRuntime] = [registeredRuntime]
    ) -> EmulatorManagementService {
        EmulatorManagementService(
            runCommand: { _, arguments in
                arguments.first == "runtime" ? runtimeList : .init(exitCode: 0, output: deviceList)
            },
            locateSimctl: { URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl") },
            androidSystemImagesRoot: { nil },
            appleDeviceSupportRoots: { [] },
            readDeviceSupportVersion: { _ in nil },
            simulatorDevicesRoot: { nil },
            measure: { _ in 8_067_000_161 },
            trashItem: { _ in },
            readRuntimeRegistry: { registry }
        )
    }
}
