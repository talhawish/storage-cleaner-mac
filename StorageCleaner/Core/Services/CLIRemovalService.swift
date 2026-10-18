import Darwin
import Foundation

enum CLIRemovalError: Error, LocalizedError, Equatable {
    case homebrewUninstallFailed(name: String, message: String)
    case nodeUninstallFailed(package: String, message: String)
    case manualRemovalRequired(URL, message: String)
    case removalFailed(URL, message: String)

    var errorDescription: String? {
        switch self {
        case let .homebrewUninstallFailed(name, message):
            "Couldn't uninstall \(name): \(message)"
        case let .nodeUninstallFailed(package, message):
            "Couldn't uninstall \(package): \(message)"
        case let .manualRemovalRequired(url, message):
            "Manual removal required for \(url.lastPathComponent): \(message)"
        case let .removalFailed(url, message):
            "Couldn't remove \(url.lastPathComponent): \(message)"
        }
    }
}

/// Removes supported CLI programs through their package manager or moves the
/// selected standalone item to the Trash.
///
/// - Homebrew formulae and casks are removed with `brew uninstall`, which also
///   tears down the symlinks Homebrew created in `bin`, `opt`, `share`, etc. and
///   keeps Homebrew's own bookkeeping consistent. Trashing the keg directly would
///   leave those symlinks dangling and Homebrew believing the package is still
///   installed — exactly the orphaned state we want to avoid.
/// - Global Node packages require their matching package manager. Moving only
///   the package folder would leave the manager's links or records behind.
/// - Everything else (version-manager versions, toolchain dirs, installed binaries)
///   is moved to the Trash. This does not claim to remove settings elsewhere.
/// - After any Homebrew removal, a safety sweep deletes broken symlinks left in the
///   Homebrew link directories, covering anything a previous partial removal orphaned.
///
/// All side effects are injected so the logic is fully testable without touching the
/// real system. Use ``live`` for production.
struct CLIRemovalService: Sendable {
    struct CommandOutput: Sendable {
        let exitCode: Int32
        let output: String

        var succeeded: Bool { exitCode == 0 }
    }

    /// Absolute path to the `brew` executable, or nil when Homebrew isn't installed.
    var locateBrew: @Sendable () -> URL?
    /// Runs a command and returns its exit code and combined stdout/stderr.
    var runCommand: @Sendable (_ tool: URL, _ arguments: [String]) async -> CommandOutput
    /// Measures an item's on-disk size before it is removed.
    var measure: @Sendable (_ url: URL) -> Int64
    /// Moves an item to the Trash.
    var trashItem: @Sendable (_ url: URL) async throws -> Void
    /// Directories swept for broken symlinks after a Homebrew removal.
    var homebrewLinkDirectories: @Sendable () -> [URL]
    /// Lists the immediate symlinks within a directory.
    var symlinks: @Sendable (_ directory: URL) -> [URL]
    /// The resolved destination of a symlink whose target is confirmed missing (`ENOENT`), or
    /// `nil` for a healthy link or one whose target cannot be inspected (unmounted volume,
    /// sandbox denial) — those are never treated as broken.
    var danglingDestination: @Sendable (_ symlink: URL) -> URL?
    /// Permanently removes a broken symlink that pointed into a removed item.
    var removeSymlink: @Sendable (_ symlink: URL) throws -> Void
    /// True when a path is an existing executable file.
    var isExecutable: @Sendable (_ url: URL) -> Bool
    /// Verifies the selected installation path is gone after a manager exits.
    var itemExists: @Sendable (_ url: URL) -> Bool
    /// User `bin` directories swept for dangling PATH symlinks after any removal
    /// (e.g. `~/.local/bin/claude` left behind when a tool's install is deleted).
    var userBinDirectories: @Sendable () -> [URL]

    /// Accumulates the result of removing each program.
    private struct Outcome {
        var deletedItems: [DeletedItem] = []
        var deletedURLs: [URL] = []
        var failed: [(URL, Error)] = []
        /// Bin/link directories swept for dangling symlinks once removals finish.
        var directoriesToSweep: Set<URL> = []

        mutating func removed(_ url: URL, _ size: Int64, method: CleanupMethod) {
            deletedItems.append(DeletedItem(originalURL: url, bytesReclaimed: size, method: method))
            deletedURLs.append(url)
        }

        mutating func recordFailure(_ url: URL, _ error: Error) {
            failed.append((url, error))
        }
    }

    func remove(_ urls: [URL]) async -> CleanupResult {
        guard !urls.isEmpty else {
            return CleanupResult(deletedURLs: [], deletedItems: [], failedURLs: [], totalBytesReclaimed: 0)
        }

        let brew = locateBrew()
        var outcome = Outcome()

        for url in urls {
            switch Self.classify(url) {
            case let .homebrew(name, isCask):
                await removeHomebrew(url, name: name, isCask: isCask, brew: brew, into: &outcome)
            case let .nodeGlobal(plan):
                await removeNodeGlobal(url, plan: plan, into: &outcome)
            case let .manualRemovalRequired(message):
                outcome.recordFailure(url, CLIRemovalError.manualRemovalRequired(url, message: message))
            case .other:
                await trash(url, into: &outcome)
            }
        }

        // Any removal can orphan a PATH symlink, so always sweep the user bin dirs. The sweep only
        // deletes links that are dangling *because of this removal*: unrelated broken links are
        // the user's business and are left alone.
        if !outcome.deletedURLs.isEmpty {
            outcome.directoriesToSweep.formUnion(userBinDirectories())
        }
        sweepBrokenSymlinks(in: outcome.directoriesToSweep, pointingInto: outcome.deletedURLs)

        return CleanupResult(
            deletedURLs: outcome.deletedURLs,
            deletedItems: outcome.deletedItems,
            failedURLs: outcome.failed,
            totalBytesReclaimed: outcome.deletedItems.reduce(0) { $0 + $1.bytesReclaimed }
        )
    }

    private func removeHomebrew(
        _ url: URL,
        name: String,
        isCask: Bool,
        brew: URL?,
        into outcome: inout Outcome
    ) async {
        outcome.directoriesToSweep.formUnion(homebrewLinkDirectories())
        guard let brew else {
            outcome.recordFailure(url, CLIRemovalError.homebrewUninstallFailed(
                name: name,
                message: "Homebrew is unavailable. Reinstall Homebrew or remove this formula with its package manager."
            ))
            return
        }

        // Measure before uninstalling — the files are gone afterwards.
        let size = measure(url)
        let output = await runCommand(brew, ["uninstall", isCask ? "--cask" : "--formula", name])
        if output.succeeded && !itemExists(url) {
            // Package-manager uninstalls delete the files outright; the space is free immediately.
            outcome.removed(url, size, method: .deletePermanently)
        } else {
            outcome.recordFailure(url, CLIRemovalError.homebrewUninstallFailed(
                name: name,
                message: output.succeeded
                    ? "Homebrew finished, but the selected installation is still present."
                    : Self.firstMeaningfulLine(of: output.output)
            ))
        }
    }

    private func removeNodeGlobal(
        _ url: URL,
        plan: NodeGlobalRemoval,
        into outcome: inout Outcome
    ) async {
        outcome.directoriesToSweep.insert(plan.binDirectory)
        guard let tool = plan.toolCandidates.first(where: isExecutable) else {
            outcome.recordFailure(url, CLIRemovalError.nodeUninstallFailed(
                package: plan.packageName,
                message: "The matching package manager is unavailable. "
                    + "Reinstall it or remove this package with its manager."
            ))
            return
        }

        // Measure before uninstalling — the files are gone afterwards.
        let size = measure(url)
        let output = await runCommand(tool, plan.arguments)
        if output.succeeded && !itemExists(url) {
            // Package-manager uninstalls delete the files outright; the space is free immediately.
            outcome.removed(url, size, method: .deletePermanently)
        } else {
            outcome.recordFailure(url, CLIRemovalError.nodeUninstallFailed(
                package: plan.packageName,
                message: output.succeeded
                    ? "The package manager finished, but the selected package is still present."
                    : Self.firstMeaningfulLine(of: output.output)
            ))
        }
    }

    private func trash(_ url: URL, into outcome: inout Outcome) async {
        let size = measure(url)
        do {
            try await trashItem(url)
            outcome.removed(url, size, method: .moveToTrash)
        } catch {
            outcome.recordFailure(url, error)
        }
    }

    private func sweepBrokenSymlinks(in directories: Set<URL>, pointingInto removedURLs: [URL]) {
        guard !removedURLs.isEmpty else { return }
        for directory in directories {
            for symlink in symlinks(directory) {
                guard let destination = danglingDestination(symlink),
                      removedURLs.contains(where: {
                          $0.matchesFilesystemURL(destination) || $0.isAncestor(of: destination)
                      }) else { continue }
                try? removeSymlink(symlink)
            }
        }
    }

    private static func firstMeaningfulLine(of output: String) -> String {
        let line = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return line ?? "The package manager reported an error."
    }
}

// MARK: - Classification

extension CLIRemovalService {
    enum ProgramKind: Equatable {
        case homebrew(name: String, isCask: Bool)
        case nodeGlobal(NodeGlobalRemoval)
        case manualRemovalRequired(message: String)
        case other
    }

    /// How to properly uninstall a globally-installed Node package.
    struct NodeGlobalRemoval: Equatable {
        let packageName: String
        /// Candidate package-manager executables, tried in order.
        let toolCandidates: [URL]
        let arguments: [String]
        /// Directory whose dangling symlinks are swept after removal.
        let binDirectory: URL
    }

    /// Classifies a program URL so it can be removed by the right mechanism.
    static func classify(_ url: URL) -> ProgramKind {
        if isSystemJDK(url) {
            return .manualRemovalRequired(
                message: "System JDKs under /Library/Java are managed by macOS or their installer."
            )
        }

        switch url.deletingLastPathComponent().lastPathComponent {
        case "Cellar":
            return .homebrew(name: url.lastPathComponent, isCask: false)
        case "Caskroom":
            return .homebrew(name: url.lastPathComponent, isCask: true)
        default:
            break
        }

        if let plan = nodeGlobalRemoval(for: url) {
            return .nodeGlobal(plan)
        }
        return .other
    }

    private static func isSystemJDK(_ url: URL) -> Bool {
        let root = URL(fileURLWithPath: "/Library/Java/JavaVirtualMachines", isDirectory: true)
        guard root.matchesFilesystemURL(url) || root.isAncestor(of: url) else { return false }
        return url.pathExtension.lowercased() == "jdk"
            || url.pathComponents.contains { $0.lowercased().hasSuffix(".jdk") }
            || root.matchesFilesystemURL(url)
    }

    /// Builds an uninstall plan for a package that lives in a `node_modules` tree,
    /// inferring the package manager and its bin directory from the path.
    static func nodeGlobalRemoval(for url: URL) -> NodeGlobalRemoval? {
        guard let nodeModules = ancestor(of: url, named: "node_modules") else { return nil }

        let parentCount = nodeModules.pathComponents.count
        let components = url.pathComponents
        guard components.count > parentCount else { return nil }

        let first = components[parentCount]
        let packageName: String
        if first.hasPrefix("@"), components.count > parentCount + 1 {
            packageName = "\(first)/\(components[parentCount + 1])"
        } else {
            packageName = first
        }

        return managerPlan(nodeModules: nodeModules, packageName: packageName)
    }

    private static func managerPlan(nodeModules: URL, packageName: String) -> NodeGlobalRemoval {
        // bun — .../.bun/install/global/node_modules
        if let bunDir = ancestor(of: nodeModules, named: ".bun") {
            let bin = bunDir.appendingPathComponent("bin")
            return NodeGlobalRemoval(
                packageName: packageName,
                toolCandidates: [bin.appendingPathComponent("bun")],
                arguments: ["remove", "-g", packageName],
                binDirectory: bin
            )
        }

        // pnpm — shims live in the PNPM_HOME directory (named "pnpm").
        if let pnpmHome = ancestor(of: nodeModules, named: "pnpm") {
            return NodeGlobalRemoval(
                packageName: packageName,
                toolCandidates: [
                    pnpmHome.appendingPathComponent("pnpm"),
                    URL(fileURLWithPath: "/opt/homebrew/bin/pnpm"),
                    URL(fileURLWithPath: "/usr/local/bin/pnpm")
                ],
                arguments: ["remove", "-g", packageName],
                binDirectory: pnpmHome
            )
        }

        // yarn classic — global bin in ~/.yarn/bin
        if ancestor(of: nodeModules, named: "yarn") != nil {
            let yarnBin = homeDirectory(from: nodeModules)?.appendingPathComponent(".yarn/bin")
            var tools: [URL] = []
            if let yarnBin { tools.append(yarnBin.appendingPathComponent("yarn")) }
            tools += [
                URL(fileURLWithPath: "/opt/homebrew/bin/yarn"),
                URL(fileURLWithPath: "/usr/local/bin/yarn")
            ]
            return NodeGlobalRemoval(
                packageName: packageName,
                toolCandidates: tools,
                arguments: ["global", "remove", packageName],
                binDirectory: yarnBin ?? nodeModules.appendingPathComponent(".bin")
            )
        }

        // npm (and version-manager Node installs) — <prefix>/lib/node_modules
        let parent = nodeModules.deletingLastPathComponent()
        let prefix = parent.lastPathComponent == "lib" ? parent.deletingLastPathComponent() : parent
        let bin = prefix.appendingPathComponent("bin")
        return NodeGlobalRemoval(
            packageName: packageName,
            toolCandidates: [bin.appendingPathComponent("npm")],
            arguments: ["uninstall", "-g", packageName],
            binDirectory: bin
        )
    }

    /// Walks up from `url` and returns the nearest ancestor (inclusive) whose last
    /// path component equals `name`.
    private static func ancestor(of url: URL, named name: String) -> URL? {
        var current = url
        while current.pathComponents.count > 1 {
            if current.lastPathComponent == name { return current }
            current = current.deletingLastPathComponent()
        }
        return nil
    }

    /// Extracts `/Users/<name>` from an absolute path, when present.
    private static func homeDirectory(from url: URL) -> URL? {
        let components = url.pathComponents
        guard components.count >= 3, components[1] == "Users" else { return nil }
        return URL(fileURLWithPath: "/\(components[1])/\(components[2])")
    }
}

// MARK: - Live implementation

extension CLIRemovalService {
    static let live = CLIRemovalService(
        locateBrew: {
            let candidates = [
                URL(fileURLWithPath: "/opt/homebrew/bin/brew"),
                URL(fileURLWithPath: "/usr/local/bin/brew")
            ]
            return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
        },
        runCommand: { tool, arguments in
            var environment = ProcessInfo.processInfo.environment
            // Keep uninstall fast and side-effect free.
            environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
            environment["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
            environment["HOMEBREW_NO_ENV_HINTS"] = "1"

            do {
                let result = try await SystemProcessExecutor(environment: environment).run(
                    executable: tool,
                    arguments: arguments
                )
                return CommandOutput(exitCode: result.exitCode, output: result.combinedOutput)
            } catch {
                return CommandOutput(exitCode: -1, output: error.localizedDescription)
            }
        },
        measure: { StorageFormatting.itemSize(at: $0) },
        trashItem: { url in
            try await WorkspaceTrashMover().moveOneToTrash(url)
        },
        homebrewLinkDirectories: {
            let prefixes = ["/opt/homebrew", "/usr/local"]
            let subdirectories = ["bin", "sbin", "opt", "lib", "etc"]
            let fileManager = FileManager.default
            return prefixes
                .flatMap { prefix in subdirectories.map { URL(fileURLWithPath: "\(prefix)/\($0)") } }
                .filter { fileManager.fileExists(atPath: $0.path) }
        },
        symlinks: { directory in
            let fileManager = FileManager.default
            guard let entries = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: []
            ) else {
                return []
            }
            return entries.filter {
                (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
            }
        },
        danglingDestination: { symlink in
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: symlink.path) else {
                return nil
            }
            let resolved = destination.hasPrefix("/")
                ? URL(fileURLWithPath: destination)
                : symlink.deletingLastPathComponent().appendingPathComponent(destination)
            var status = stat()
            // Only a definite "no such file" counts; EPERM/EACCES means "can't tell".
            guard lstat(resolved.path, &status) != 0, errno == ENOENT else { return nil }
            return resolved.standardizedFileURL
        },
        removeSymlink: { symlink in
            try FileManager.default.removeItem(at: symlink)
        },
        isExecutable: { FileManager.default.isExecutableFile(atPath: $0.path) },
        itemExists: { FileManager.default.fileExists(atPath: $0.path) },
        userBinDirectories: {
            let fileManager = FileManager.default
            let home = UserHomeDirectory.url
            let candidates = [
                home.appendingPathComponent(".local/bin"),
                home.appendingPathComponent("bin"),
                home.appendingPathComponent(".bin"),
                home.appendingPathComponent("go/bin"),
                home.appendingPathComponent(".deno/bin"),
                home.appendingPathComponent(".cargo/bin"),
                home.appendingPathComponent(".bun/bin"),
                URL(fileURLWithPath: "/usr/local/bin")
            ]
            return candidates.filter { fileManager.fileExists(atPath: $0.path) }
        }
    )
}
