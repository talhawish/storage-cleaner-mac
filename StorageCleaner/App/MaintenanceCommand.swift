#if DEBUG
import Foundation

/// Runs Quick Clean and the Emulators screen without a window, for development builds:
///
///     StorageCleaner --maintenance --plan plan.json            # preview, writes the plan
///     StorageCleaner --maintenance --plan plan.json --clean    # removes what the plan lists
///
/// `--delete-emulator-folders` deletes the plan's Android devices, Android images, and device
/// support for good instead of moving them to the Trash.
///
/// It goes through the same scanner, cleanup service, and history as the app. Cleaning scans again
/// and removes only items that are in the reviewed plan, still offered, and not in use, so a project
/// or cache that came into use since the preview is left alone. Edit the plan to keep something.
///
/// Compiled out of release builds, where cleanup belongs behind the app's confirmation and paywall.
@MainActor
struct MaintenanceCommand {
    struct PlanEntry: Codable, Equatable {
        let id: String
        let title: String
        let bytes: Int64
    }

    struct Plan: Codable, Equatable {
        /// Quick Clean items by option ID.
        var options: [String: [PlanEntry]]
        /// Simulators, runtimes, device support, and Android images and devices.
        var emulators: [PlanEntry]
    }

    enum Failure: LocalizedError {
        case missingPlan

        var errorDescription: String? {
            "Pass --plan <file>: the preview writes it, and --clean reads it."
        }
    }

    static let flag = "--maintenance"

    private let planURL: URL
    private let cleans: Bool
    private let emulatorService: any EmulatorsServicing
    private let container: AppContainer
    private let output: (String) -> Void

    init(
        arguments: [String],
        container: AppContainer,
        output: @escaping (String) -> Void = { print($0) }
    ) throws {
        guard let index = arguments.firstIndex(of: "--plan"), arguments.indices.contains(index + 1) else {
            throw Failure.missingPlan
        }
        planURL = URL(fileURLWithPath: arguments[index + 1])
        cleans = arguments.contains("--clean")
        self.container = container
        self.output = output
        emulatorService = arguments.contains("--delete-emulator-folders")
            ? container.emulatorService.skippingTrash
            : container.emulatorService
    }

    func run(historyStore: (any ScanHistoryStore)?) async throws {
        let plan = cleans ? try JSONDecoder().decode(Plan.self, from: Data(contentsOf: planURL)) : nil
        // No permission handler: security-scoped bookmarks only matter inside the App Sandbox, and
        // this never runs there. macOS privacy protection still applies.
        let scan = await QuickCleanScanner(
            enabledIDs: plan.map { Set($0.options.filter { !$0.value.isEmpty }.keys) } ?? CleanupOptionsRegistry.allIDs,
            sources: container.quickCleanSources
        ).scan()
        let emulators = emulatorService
            .measuringRemainingSizes(in: await emulatorService.discover())

        guard let plan else {
            try writePlan(scan: scan, emulators: emulators)
            return
        }
        await clean(plan, scan: scan, emulators: emulators, historyStore: historyStore)
    }

    // MARK: - Preview

    private func writePlan(scan: QuickCleanScan, emulators: [EmulatorImage]) throws {
        var plan = Plan(options: [:], emulators: [])
        for category in scan.populatedCategories {
            output("\n\(category.name) [\(category.id)] · \(category.safety) · \(formatted(category.bytes))")
            plan.options[category.id] = category.items.map { item in
                let usage = item.inUseBy.map { "\tin use by \($0)" } ?? ""
                output("  \(formatted(item.bytes))\t\(item.title)\t\(item.detail)\(usage)")
                return PlanEntry(id: Self.identifier(of: item), title: item.title, bytes: item.bytes)
            }
        }
        output("\nSimulators & emulators")
        plan.emulators = emulators.filter(\.isRemovable).map { image in
            output("  \(formatted(image.bytes))\t\(image.platform.title): \(image.title)\t\(image.id)")
            return PlanEntry(id: image.id, title: image.title, bytes: image.bytes)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(plan).write(to: planURL)
        output("\nNothing was removed. Plan: \(planURL.path)")
    }

    // MARK: - Clean

    private func clean(
        _ plan: Plan,
        scan: QuickCleanScan,
        emulators: [EmulatorImage],
        historyStore: (any ScanHistoryStore)?
    ) async {
        let viewModel = DashboardViewModel(
            scanner: container.storageScanner,
            permissionHandler: container.permissionHandler,
            cleanupService: container.cleanupService,
            dockerService: container.dockerService,
            emulatorService: emulatorService,
            quickCleanSources: container.quickCleanSources,
            diskSpaceReader: container.diskSpaceReader,
            historyStore: historyStore
        )
        let planned = plan.options.mapValues { Set($0.map(\.id)) }
        let items = scan.categories.flatMap { category in
            category.items.filter {
                $0.inUseBy == nil && planned[category.id]?.contains(Self.identifier(of: $0)) == true
            }
        }
        let outcome = await viewModel.quickClean(QuickCleanRequest(
            urls: items.compactMap(\.url),
            actions: items.compactMap { item in
                item.target.action.map { QuickCleanActionRequest(action: $0, estimatedBytes: item.bytes) }
            }
        ))
        output("Freed \(formatted(outcome.freedBytes)) in \(outcome.freedCount) items")
        output("Moved \(formatted(outcome.trashedBytes)) in \(outcome.trashedCount) items to the Trash")
        for (url, error) in outcome.files.failedURLs { output("FAILED \(url.path): \(error.localizedDescription)") }
        for action in outcome.failedActions { output("FAILED \(action.failureMessage ?? "")") }

        let plannedImages = Set(plan.emulators.map(\.id))
        let images = emulators.filter { $0.isRemovable && plannedImages.contains($0.id) }
        let removal = await emulatorService.remove(images)
        await viewModel.reconcileEmulatorCleanup(removal, removedImages: images)
        output("Removed \(removal.removedCount) emulator items, \(formatted(removal.totalBytesReclaimed))")
        for failure in removal.failures { output("FAILED \(failure.id): \(failure.message)") }

        let plannedCount = planned.values.reduce(0) { $0 + $1.count } + plannedImages.count
        output("Left \(plannedCount - items.count - images.count) planned items that are gone or in use now")
    }

    private static func identifier(of item: QuickCleanItem) -> String {
        item.url?.standardizedFileURL.path ?? item.title
    }

    private func formatted(_ bytes: Int64) -> String {
        StorageFormatting.bytes(bytes)
    }
}
#endif
