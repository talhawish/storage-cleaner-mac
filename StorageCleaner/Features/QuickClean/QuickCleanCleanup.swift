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
    /// The user asked for the space now: nothing goes to the Trash.
    var skipsTrash = false

    var isEmpty: Bool { urls.isEmpty && actions.isEmpty }
}

struct QuickCleanActionOutcome: Hashable, Sendable {
    let action: QuickCleanAction
    let reclaimedBytes: Int64
    /// `nil` when the action succeeded.
    let failureMessage: String?
    /// `.moveToTrash` when the space is only freed once the Trash is emptied.
    var method: CleanupMethod = .deletePermanently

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

    /// Bytes free on disk now.
    var freedBytes: Int64 { bytes(using: .deletePermanently) }
    var freedCount: Int { count(using: .deletePermanently) }

    /// Bytes that only moved to the Trash and stay allocated until it is emptied.
    var trashedBytes: Int64 { bytes(using: .moveToTrash) }
    var trashedCount: Int { count(using: .moveToTrash) }

    private func bytes(using method: CleanupMethod) -> Int64 {
        files.bytesReclaimed(using: method)
            + succeededActions.reduce(0) { $1.method == method ? $0 + $1.reclaimedBytes : $0 }
    }

    private func count(using method: CleanupMethod) -> Int {
        files.deletedCount(using: method) + succeededActions.filter { $0.method == method }.count
    }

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
    func perform(_ requests: [QuickCleanActionRequest], skippingTrash: Bool) async -> [QuickCleanActionOutcome]
}

/// Reclaims Docker space through the Docker CLI and removes simulators and Android devices, reusing
/// the same services as the Docker and Emulators screens.
struct QuickCleanActionPerformer: QuickCleanActionPerforming {
    let docker: DockerService
    let emulators: any EmulatorsServicing

    func perform(_ requests: [QuickCleanActionRequest], skippingTrash: Bool) async -> [QuickCleanActionOutcome] {
        var outcomes: [QuickCleanActionOutcome] = []
        var deviceRequests: [QuickCleanActionRequest] = []

        for request in requests {
            guard !Task.isCancelled else { break }
            switch request.action {
            case .dockerBuildCache:
                outcomes.append(Self.outcome(for: request, result: await docker.pruneBuilderCache()))
            case .dockerDanglingImages:
                outcomes.append(Self.outcome(for: request, result: await docker.pruneDanglingImages()))
            case .removeDevice:
                deviceRequests.append(request)
            }
        }
        if !deviceRequests.isEmpty, !Task.isCancelled {
            outcomes += await removeDevices(deviceRequests, skippingTrash: skippingTrash)
        }
        return outcomes
    }

    private func removeDevices(
        _ requests: [QuickCleanActionRequest],
        skippingTrash: Bool
    ) async -> [QuickCleanActionOutcome] {
        let service = skippingTrash ? emulators.skippingTrash : emulators
        let result = await service.remove(requests.compactMap(\.action.device))
        let removed = Set(result.removedIDs)
        let failures = Dictionary(
            result.failures.map { ($0.id, $0.message) },
            uniquingKeysWith: { first, _ in first }
        )

        return requests.compactMap { request in
            guard let image = request.action.device else { return nil }
            if removed.contains(image.id) {
                return QuickCleanActionOutcome(
                    action: request.action,
                    reclaimedBytes: request.estimatedBytes,
                    failureMessage: nil,
                    method: request.action.movesToTrash && !skippingTrash ? .moveToTrash : .deletePermanently
                )
            }
            return QuickCleanActionOutcome(
                action: request.action,
                reclaimedBytes: 0,
                failureMessage: failures[image.id] ?? "\(image.title) could not be removed."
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
