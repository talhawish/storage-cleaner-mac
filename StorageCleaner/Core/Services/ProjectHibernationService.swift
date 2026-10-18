import Foundation

/// The result of hibernating a single project.
struct HibernationOutcome: Identifiable, Sendable {
    let project: ProjectInfo
    /// Bytes of regenerable dependencies removed (deleted, or moved to the Trash).
    let reclaimedBytes: Int64
    /// Number of dependency directories removed.
    let removedDirectoryCount: Int
    /// Dependency bytes still present after the operation. Non-zero when an
    /// operation partially succeeds, so the UI can remain accurate.
    let remainingDependencyBytes: Int64
    let failureReason: String?

    var id: UUID { project.id }
    var succeeded: Bool { failureReason == nil }
}

/// Aggregate result of a hibernation request.
struct HibernationSummary: Sendable {
    let outcomes: [HibernationOutcome]

    var succeeded: [HibernationOutcome] { outcomes.filter(\.succeeded) }
    var failed: [HibernationOutcome] { outcomes.filter { !$0.succeeded } }

    /// Bytes reclaimed across every project, including the part of a project that hibernated
    /// only partially — those directories are gone too.
    var reclaimedBytes: Int64 {
        outcomes.reduce(0) { $0 + $1.reclaimedBytes }
    }
}

/// Hibernates a project by removing its regenerable dependency directories
/// (`node_modules`, `target`, `.build`, `.gradle`, `vendor`, …), reclaiming space
/// while leaving every hand-written source file untouched. The project folder
/// itself is **never** removed. Directories `CleanupMethodResolver` recognizes as
/// rebuildable are deleted immediately so the space is actually freed; anything
/// else moves to the Trash. Runs off the main actor so the UI is never blocked.
actor ProjectHibernationService {
    /// How a reclaimed dependency directory is removed. Production resolves each
    /// directory's method (delete regenerable output, trash anything else); tests
    /// substitute a hard delete to keep their fixtures self-contained and avoid
    /// touching the real Trash.
    enum Removal: Sendable {
        case resolved(CleanupMethodResolver)
        case delete
    }

    private let fileManager = FileManager.default
    private let removal: Removal
    private let trashMover: any TrashMoving

    init(removal: Removal = .resolved(.live), trashMover: any TrashMoving = WorkspaceTrashMover()) {
        self.removal = removal
        self.trashMover = trashMover
    }

    func hibernate(_ projects: [ProjectInfo]) async -> HibernationSummary {
        var outcomes: [HibernationOutcome] = []
        for project in projects {
            guard !Task.isCancelled else { break }
            outcomes.append(await hibernate(project))
        }
        return HibernationSummary(outcomes: outcomes)
    }

    func hibernate(_ project: ProjectInfo) async -> HibernationOutcome {
        guard fileManager.fileExists(atPath: project.path.path) else {
            return outcome(project, reason: "The project folder no longer exists.")
        }

        let directories = ProjectDependencyInventory.directories(for: project, fileManager: fileManager)
        guard !directories.isEmpty else {
            return outcome(
                project,
                reason: ProjectDependencyInventory.unavailableDependenciesMessage(for: project)
            )
        }

        var reclaimed: Int64 = 0
        var removed = 0
        var failures: [String] = []
        for directory in directories {
            guard !Task.isCancelled else {
                failures.append("the remaining dependencies because hibernation was cancelled")
                break
            }
            let size = ProjectDependencyInventory.allocatedSize(of: directory, fileManager: fileManager)
            guard !Task.isCancelled else {
                failures.append("the remaining dependencies because hibernation was cancelled")
                break
            }
            do {
                try await remove(directory)
                reclaimed += size
                removed += 1
            } catch {
                failures.append("\(directory.path): \(error.localizedDescription)")
            }
        }

        let reason = failures.isEmpty
            ? nil
            : "Couldn't remove \(failures.joined(separator: ", "))."
        let remainingBytes = ProjectDependencyInventory.directories(
            for: project,
            fileManager: fileManager
        ).reduce(Int64(0)) {
            $0 + ProjectDependencyInventory.allocatedSize(of: $1, fileManager: fileManager)
        }
        return HibernationOutcome(
            project: project,
            reclaimedBytes: reclaimed,
            removedDirectoryCount: removed,
            remainingDependencyBytes: remainingBytes,
            failureReason: reason
        )
    }

    // MARK: - Helpers

    private func outcome(_ project: ProjectInfo, reason: String) -> HibernationOutcome {
        HibernationOutcome(
            project: project,
            reclaimedBytes: 0,
            removedDirectoryCount: 0,
            remainingDependencyBytes: project.dependencySize,
            failureReason: reason
        )
    }

    private func remove(_ url: URL) async throws {
        switch removal {
        case let .resolved(resolver) where resolver.method(for: url) == .deletePermanently:
            _ = try PermanentItemRemover.remove(url, fileManager: fileManager)
        case .resolved:
            try await trashMover.moveOneToTrash(url)
        case .delete:
            try fileManager.removeItem(at: url)
        }
    }

}
