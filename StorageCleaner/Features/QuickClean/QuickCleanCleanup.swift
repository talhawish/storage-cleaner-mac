import Foundation

/// A tool action the user confirmed, with the size the scan measured for it. Docker and simctl
/// don't report what they freed in a parseable form, so a successful action reclaims its estimate.
struct QuickCleanActionRequest: Hashable, Sendable {
    let action: QuickCleanAction
    let estimatedBytes: Int64
}

/// Everything one Quick Clean confirmation asks for.
struct QuickCleanRequest: Sendable {
    let urls: [URL]
    let actions: [QuickCleanActionRequest]

    var isEmpty: Bool { urls.isEmpty && actions.isEmpty }
}

struct QuickCleanActionOutcome: Hashable, Sendable {
    let action: QuickCleanAction
    let reclaimedBytes: Int64
    /// `nil` when the action succeeded.
    let failureMessage: String?

    var succeeded: Bool { failureMessage == nil }
}

/// What a Quick Clean run really did: the file cleanup result plus each tool action.
struct QuickCleanOutcome: Sendable {
    let files: CleanupResult
    let actions: [QuickCleanActionOutcome]

    static let empty = QuickCleanOutcome(files: .empty, actions: [])

    var succeededActions: [QuickCleanActionOutcome] { actions.filter(\.succeeded) }
    var failedActions: [QuickCleanActionOutcome] { actions.filter { !$0.succeeded } }

    var cleanedCount: Int { files.deletedCount + succeededActions.count }
    var failedCount: Int { files.failedCount + failedActions.count }

    /// Bytes free on disk now: permanently deleted files and every successful tool action.
    var freedBytes: Int64 {
        files.bytesReclaimed(using: .deletePermanently) + succeededActions.reduce(0) { $0 + $1.reclaimedBytes }
    }

    var freedCount: Int {
        files.deletedCount(using: .deletePermanently) + succeededActions.count
    }

    /// Bytes that only moved to the Trash and stay allocated until it is emptied.
    var trashedBytes: Int64 { files.bytesReclaimed(using: .moveToTrash) }
    var trashedCount: Int { files.deletedCount(using: .moveToTrash) }

    /// Reclaimed bytes per cleaned target. A file that also appears in `failedURLs` is excluded.
    var reclaimedBytesByTarget: [QuickCleanTarget: Int64] {
        let failedURLs = Set(files.failedURLs.map(\.0))
        var bytes: [QuickCleanTarget: Int64] = [:]
        for item in files.deletedItems where !failedURLs.contains(item.originalURL) {
            bytes[.file(item.originalURL)] = bytes[.file(item.originalURL)] ?? item.bytesReclaimed
        }
        for outcome in succeededActions {
            bytes[.action(outcome.action)] = outcome.reclaimedBytes
        }
        return bytes
    }

    /// One sample reason per failure source, for the success view's warning line.
    var failureMessages: [String] {
        let fileMessage = files.failedURLs.first.map { $0.1.localizedDescription }
        return ([fileMessage] + failedActions.map(\.failureMessage)).compactMap { $0 }
    }
}

/// Runs the tool actions Quick Clean found. Injected so the view model and the dashboard can be
/// tested without Docker or Xcode installed.
protocol QuickCleanActionPerforming: Sendable {
    func perform(_ requests: [QuickCleanActionRequest]) async -> [QuickCleanActionOutcome]
}

/// Reclaims Docker space through the Docker CLI and deletes simulators through `simctl`, reusing
/// the same services as the Docker and Emulators screens.
struct QuickCleanActionPerformer: QuickCleanActionPerforming {
    let docker: DockerService
    let emulators: any EmulatorsServicing

    func perform(_ requests: [QuickCleanActionRequest]) async -> [QuickCleanActionOutcome] {
        var outcomes: [QuickCleanActionOutcome] = []
        var simulatorRequests: [QuickCleanActionRequest] = []

        for request in requests {
            guard !Task.isCancelled else { break }
            switch request.action {
            case .dockerBuildCache:
                outcomes.append(Self.outcome(for: request, result: await docker.pruneBuilderCache()))
            case .dockerDanglingImages:
                outcomes.append(Self.outcome(for: request, result: await docker.pruneDanglingImages()))
            case .deleteSimulator:
                simulatorRequests.append(request)
            }
        }
        if !simulatorRequests.isEmpty, !Task.isCancelled {
            outcomes += await deleteSimulators(simulatorRequests)
        }
        return outcomes
    }

    private func deleteSimulators(_ requests: [QuickCleanActionRequest]) async -> [QuickCleanActionOutcome] {
        let images = requests.compactMap { request -> EmulatorImage? in
            guard case let .deleteSimulator(image) = request.action else { return nil }
            return image
        }
        let result = await emulators.remove(images)
        let removed = Set(result.removedIDs)
        let failures = Dictionary(
            result.failures.map { ($0.id, $0.message) },
            uniquingKeysWith: { first, _ in first }
        )

        return requests.compactMap { request in
            guard case let .deleteSimulator(image) = request.action else { return nil }
            if removed.contains(image.id) {
                return QuickCleanActionOutcome(
                    action: request.action,
                    reclaimedBytes: request.estimatedBytes,
                    failureMessage: nil
                )
            }
            return QuickCleanActionOutcome(
                action: request.action,
                reclaimedBytes: 0,
                failureMessage: failures[image.id] ?? "\(image.title) could not be deleted."
            )
        }
    }

    private static func outcome(
        for request: QuickCleanActionRequest,
        result: DockerActionResult
    ) -> QuickCleanActionOutcome {
        QuickCleanActionOutcome(
            action: request.action,
            reclaimedBytes: result.succeeded ? request.estimatedBytes : 0,
            failureMessage: result.succeeded ? nil : result.message
        )
    }
}
