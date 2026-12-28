import Foundation

/// Keeps the installed command-line tools and their sizes while the user visits other screens.
@MainActor
@Observable
final class CLIProgramsViewModel {
    typealias Discovery = @Sendable () -> [CLIProgram]
    typealias Measurement = @Sendable (URL) -> Int64

    private(set) var programs: [CLIProgram] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isLoading = true
    /// The user cancelled before anything was found, which is not the same as having no tools.
    private(set) var wasStopped = false

    private let permissionHandler: (any StoragePermissionHandling)?
    private let discover: Discovery
    private let measure: Measurement
    private var loadTask: Task<Void, Never>?

    init(
        permissionHandler: (any StoragePermissionHandling)? = nil,
        discover: @escaping Discovery = { CLIProgramCatalog.discoverInstalled() },
        measure: @escaping Measurement = { StorageFormatting.itemSize(at: $0) }
    ) {
        self.permissionHandler = permissionHandler
        self.discover = discover
        self.measure = measure
    }

    /// `nil` until every size is known: a partial or scan-only figure would jump as sizes arrive.
    var totalBytes: Int64? {
        sizes.isEmpty && !programs.isEmpty ? nil : sizes.values.reduce(0, +)
    }

    /// Call when the screen appears. A load already under way keeps running.
    func refresh() {
        guard loadTask == nil else { return }
        reload()
    }

    /// Loads again behind whatever is on screen, for example after a removal.
    func reload() {
        loadTask?.cancel()
        isLoading = true
        wasStopped = false
        loadTask = Task { [weak self] in await self?.load() }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        isLoading = false
        wasStopped = programs.isEmpty
    }

    /// Two phases: the list appears as soon as it is discovered, then each program is sized in the
    /// background, because sizing hundreds of global packages can take a moment.
    private func load() async {
        // Sandboxed builds need the Home grant to enumerate ~/.local/bin, ~/.opencode/bin, etc.
        let access = permissionHandler?.beginHomeFolderAccess()
        defer { access?.stop() }

        let discovered = await Task.detached(priority: .userInitiated) { [discover] in discover() }.value
        guard !Task.isCancelled else { return }
        programs = discovered
        let urls = Set(discovered.map(\.url))
        sizes = sizes.filter { urls.contains($0.key) }
        isLoading = false

        let measured = await Self.sizes(of: discovered.map(\.url), measure: measure)
        guard !Task.isCancelled else { return }
        sizes = measured
        loadTask = nil
    }

    nonisolated private static func sizes(
        of urls: [URL],
        measure: @escaping Measurement
    ) async -> [URL: Int64] {
        await withTaskGroup(of: (URL, Int64)?.self) { group in
            for url in urls {
                group.addTask(priority: .utility) {
                    Task.isCancelled ? nil : (url, measure(url))
                }
            }
            return await group.reduce(into: [:]) { sizes, result in
                if let result { sizes[result.0] = result.1 }
            }
        }
    }
}
