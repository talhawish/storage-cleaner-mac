import XCTest
@testable import StorageCleaner

final class AndroidVirtualDeviceTests: XCTestCase {
    private final class TrashLog: @unchecked Sendable {
        var names: [String] = []
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "AVD-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeDevice(_ name: String, running: Bool = false) throws {
        let folder = root.appending(path: "\(name).avd")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 8_192).write(to: folder.appending(path: "userdata-qemu.img"))
        try Data("target=android-35\n".utf8).write(to: root.appending(path: "\(name).ini"))
        if running { try Data().write(to: folder.appending(path: "hardware-qemu.ini.lock")) }
    }

    func testDiscoversDevicesAndLocksRunningOnes() throws {
        try makeDevice("Pixel_9")
        try makeDevice("Busy", running: true)

        let devices = EmulatorManagementService.androidVirtualDevices(in: root).sorted { $0.title < $1.title }

        XCTAssertEqual(devices.map(\.title), ["Busy", "Pixel 9"])
        XCTAssertEqual(devices.map(\.versionLabel), ["API 35", "API 35"])
        XCTAssertEqual(devices.map(\.isRemovable), [false, true])
        XCTAssertNotNil(devices.first?.lockedReason)
        XCTAssertEqual(devices.last?.removal.isReversible, true)
    }

    func testLockFileLeftBehindDoesNotMeanRunningUnlessItIsHeld() throws {
        try makeDevice("Pixel_9")
        let folder = root.appending(path: "Pixel_9.avd")
        let lock = folder.appending(path: "multiinstance.lock")
        try Data().write(to: lock)
        XCTAssertFalse(AndroidStudioCacheDiscovery.isRunning(folder, fileManager: .default))

        let descriptor = open(lock.path, O_RDWR)
        defer { close(descriptor) }
        XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), 0)
        XCTAssertTrue(AndroidStudioCacheDiscovery.isRunning(folder, fileManager: .default))
    }

    func testRemovalTrashesTheDeviceAndItsRegistration() async throws {
        try makeDevice("Pixel_9")
        let log = TrashLog()
        let service = EmulatorManagementService(
            runCommand: { _, _ in .init(exitCode: 1, output: "") },
            locateSimctl: { nil },
            androidSystemImagesRoot: { nil },
            appleDeviceSupportRoots: { [] },
            readDeviceSupportVersion: { _ in nil },
            simulatorDevicesRoot: { nil },
            measure: { _ in 500 },
            trashItem: { log.names.append($0.lastPathComponent) },
            androidDevicesRoot: { [root] in root }
        )

        let devices = service.measuringRemainingSizes(in: await service.discover())
        let result = await service.remove(devices)

        XCTAssertEqual(log.names, ["Pixel_9.avd", "Pixel_9.ini"])
        XCTAssertEqual(result.totalBytesReclaimed, 500)
        XCTAssertTrue(result.failures.isEmpty)
    }
}
