import Foundation

/// Keeps the installed-app inventory while the user visits other screens, so coming back shows
/// the last results at once and refreshes them quietly.
@MainActor
@Observable
final class AppsViewModel {
    enum State: Equatable {
        case loading
        case loaded
        case permissionRequired
        /// The user cancelled before anything was found, which is not the same as having no apps.
        case stopped
    }

    typealias Discovery = @Sendable () async -> [AppItem]

    private(set) var apps: [AppItem] = []
    private(set) var state: State = .loading

    private let service: AppInventoryService
    private let discover: Discovery
    private let permissionHandler: (any StoragePermissionHandling)?
    private var loadTask: Task<Void, Never>?

    init(permissionHandler: (any StoragePermissionHandling)? = nil, discover: Discovery? = nil) {
        let service = AppInventoryService(permissionHandler: permissionHandler)
        self.service = service
        self.discover = discover ?? { await service.scanInstalledApps() }
        self.permissionHandler = permissionHandler
    }

    var totalBytes: Int64 { apps.reduce(0) { $0 + $1.sizeBytes } }

    /// Call when the screen appears. A load already under way keeps running.
    func refresh() {
        guard loadTask == nil else { return }
        load()
    }

    func rescan() {
        loadTask?.cancel()
        state = .loading
        load()
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        state = apps.isEmpty ? .stopped : .loaded
    }

    func uninstall(_ app: AppItem) async throws {
        try await service.uninstallApp(app)
        apps.removeAll { $0.id == app.id }
    }

    func revealInFinder(_ app: AppItem) {
        service.revealInFinder(app)
    }

    private func load() {
        if apps.isEmpty { state = .loading }
        if let permissionHandler,
           !permissionHandler.requestApplicationsFolderAccess(
               for: URL(fileURLWithPath: "/Applications", isDirectory: true)
           ) {
            state = .permissionRequired
            loadTask = nil
            return
        }
        loadTask = Task { [weak self, discover] in
            let found = await discover()
            guard !Task.isCancelled, let self else { return }
            apps = found
            state = .loaded
            loadTask = nil
        }
    }
}
