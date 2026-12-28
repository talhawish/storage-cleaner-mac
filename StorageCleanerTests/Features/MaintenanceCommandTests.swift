import XCTest
@testable import StorageCleaner

/// The development command must hand over only what is both in the reviewed plan and still offered.
/// The cleanup service here records what it is asked to remove; nothing is deleted.
@MainActor
final class MaintenanceCommandTests: XCTestCase {
    private final class Log { var lines: [String] = [] }

    private let planURL = FileManager.default.temporaryDirectory.appending(path: "plan-\(UUID().uuidString).json")

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: planURL)
    }

    private func build(_ name: String) -> ProjectBuildOutputDiscovery.Output {
        .init(url: URL(fileURLWithPath: "/nonexistent/\(name)"), bytes: 4_096, title: name)
    }

    private func container(
        offering builds: [ProjectBuildOutputDiscovery.Output],
        inUse: String? = nil,
        cleanupService: any CleanupService = RecordingCleanupService()
    ) -> AppContainer {
        let demo = AppContainer.current(arguments: ["--use-demo-scanner"])
        var sources = QuickCleanSources.none
        sources.buildOutput = { .init(regenerable: builds) }
        sources.openFileHolders = { urls in
            Dictionary(uniqueKeysWithValues: urls.filter { $0.lastPathComponent == inUse }.map { ($0, "java") })
        }
        return AppContainer(
            storageScanner: demo.storageScanner,
            permissionHandler: demo.permissionHandler,
            cleanupService: cleanupService,
            diskSpaceReader: demo.diskSpaceReader,
            subscriptionService: demo.subscriptionService,
            dockerService: demo.dockerService,
            emulatorService: demo.emulatorService,
            quickCleanSources: sources
        )
    }

    private func writePlan(_ builds: [ProjectBuildOutputDiscovery.Output]) throws {
        let entries = builds.map { MaintenanceCommand.PlanEntry(id: $0.url.path, title: $0.title, bytes: $0.bytes) }
        let plan = MaintenanceCommand.Plan(options: ["active-project-builds": entries], emulators: [])
        try JSONEncoder().encode(plan).write(to: planURL)
    }

    func testCleanRemovesOnlyPlannedItemsThatAreStillOfferedAndNotInUse() async throws {
        try writePlan([build("planned"), build("busy"), build("no-longer-offered")])
        let log = Log()
        let service = RecordingCleanupService()

        try await MaintenanceCommand(
            arguments: ["--maintenance", "--plan", planURL.path, "--clean"],
            container: container(
                offering: [build("planned"), build("busy"), build("unplanned")],
                inUse: "busy",
                cleanupService: service
            ),
            output: { log.lines.append($0) }
        ).run(historyStore: nil)

        XCTAssertEqual(service.requested.map(\.lastPathComponent), ["planned"])
        XCTAssertEqual(log.lines.last, "Left 2 planned items that are gone or in use now")
    }

    func testPlanFileIsRequired() {
        XCTAssertThrowsError(
            try MaintenanceCommand(arguments: ["--maintenance"], container: container(offering: []))
        ) { XCTAssertTrue($0.localizedDescription.contains("--plan")) }
    }
}

private final class RecordingCleanupService: @unchecked Sendable, CleanupService {
    private let lock = NSLock()
    private var urls: [URL] = []

    var requested: [URL] { lock.withLock { urls } }

    func delete(urls: [URL]) async -> CleanupResult {
        lock.withLock { self.urls += urls }
        let items = urls.map { DeletedItem(originalURL: $0, bytesReclaimed: 1, method: .deletePermanently) }
        return CleanupResult(
            deletedURLs: urls,
            deletedItems: items,
            failedURLs: [],
            totalBytesReclaimed: Int64(items.count)
        )
    }
}
