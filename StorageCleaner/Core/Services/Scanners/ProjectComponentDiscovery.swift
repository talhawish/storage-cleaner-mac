import Foundation

/// Finds project boundaries at any depth inside a repository without emitting
/// them as separate top-level projects. Generated directories are pruned while
/// nested source projects remain discoverable at any depth.
enum ProjectComponentDiscovery {
    static func discover(
        in projectRoot: URL,
        rootTechnology: ProjectTechnology,
        fileManager: FileManager = .default
    ) -> [ProjectComponentInfo] {
        var components: [ProjectComponentInfo] = []
        guard let enumerator = fileManager.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return components }

        while !Task.isCancelled {
            let hasCandidate = autoreleasepool {
                guard let candidate = enumerator.nextObject() as? URL else { return false }
                guard (try? candidate.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
                    return true
                }
                switch visit(candidate, rootTechnology: rootTechnology, fileManager: fileManager) {
                case .descend:
                    break
                case .prune:
                    enumerator.skipDescendants()
                case let .component(component):
                    components.append(component)
                    enumerator.skipDescendants()
                }
                return true
            }
            guard hasCandidate else { break }
        }

        return components.sorted { $0.path.path < $1.path.path }
    }

    private enum CandidateVisit {
        case descend
        case prune
        case component(ProjectComponentInfo)
    }

    /// Path rules first (no I/O), then one listing shared by the Flutter SDK
    /// check and every project marker.
    private static func visit(
        _ candidate: URL,
        rootTechnology: ProjectTechnology,
        fileManager: FileManager
    ) -> CandidateVisit {
        if ProjectDiscoveryTraversalPolicy.shouldSkipComponent(at: candidate, rootTechnology: rootTechnology) {
            return .prune
        }
        guard let contents = ProjectDetector.directoryContents(at: candidate, fileManager: fileManager) else {
            return .descend
        }
        if ProjectDiscoveryTraversalPolicy.isFlutterSDKCheckout(
            candidate,
            contents: contents,
            fileManager: fileManager
        ) {
            return .prune
        }

        let technologies = ProjectDetector.detectAll(at: candidate, contents: contents, fileManager: fileManager)
        guard let technology = ProjectDetector.primaryTechnology(in: technologies) else { return .descend }
        let frameworks = technologies.reduce(into: Set<ProjectFramework>()) { result, stack in
            result.formUnion(ProjectFramework.detected(
                at: candidate,
                technology: stack,
                fileManager: fileManager
            ))
        }
        return .component(ProjectComponentInfo(
            name: candidate.lastPathComponent,
            path: candidate,
            technology: technology,
            technologies: technologies,
            frameworks: frameworks
        ))
    }
}
