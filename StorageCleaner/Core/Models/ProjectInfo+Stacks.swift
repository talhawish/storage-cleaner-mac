import Foundation

/// How a project is named when its folder mixes stacks — e.g. a Flutter app with a Nuxt
/// dashboard and Firebase functions, or a JavaScript monorepo holding a Flutter mobile app.
extension ProjectInfo {
    /// Most stacks named before the label collapses the rest into "+N".
    static let maximumNamedStacks = 3

    /// A `package.json` root with no framework of its own that only hosts nested apps. Its
    /// identity comes from those apps; any other root keeps its own identity.
    static func isBareJavaScriptWorkspace(
        technology: ProjectTechnology,
        directFrameworks: Set<ProjectFramework>,
        components: [ProjectComponentInfo]
    ) -> Bool {
        technology == .nodeJS && directFrameworks.isEmpty && !components.isEmpty
    }

    /// Icon identity: the root's own stack, so a Flutter app with a Nuxt landing page stays
    /// Flutter. Nested frameworks only name a bare JavaScript workspace.
    static func identity(
        technology: ProjectTechnology,
        directFrameworks: Set<ProjectFramework>,
        components: [ProjectComponentInfo]
    ) -> ProjectIconFallback {
        guard isBareJavaScriptWorkspace(
            technology: technology,
            directFrameworks: directFrameworks,
            components: components
        ) else {
            return ProjectIconFallback(frameworks: directFrameworks, technology: technology)
        }
        let nested = components.reduce(into: directFrameworks) { $0.formUnion($1.frameworks) }
        return ProjectIconFallback(frameworks: nested, technology: technology)
    }

    /// Distinct stack names: the root's own first, then nested apps by how many use each stack.
    var stackNames: [String] {
        var counts: [String: Int] = [:]
        for component in components {
            counts[Self.stackName(frameworks: component.frameworks, technology: component.technology), default: 0] += 1
        }
        var names: [String] = []
        if !Self.isBareJavaScriptWorkspace(
            technology: technology,
            directFrameworks: directFrameworks,
            components: components
        ) {
            names.append(Self.stackName(frameworks: directFrameworks, technology: technology))
        }
        let nested = counts.keys.sorted { lhs, rhs in
            let lhsCount = counts[lhs] ?? 0
            let rhsCount = counts[rhs] ?? 0
            return lhsCount == rhsCount ? lhs < rhs : lhsCount > rhsCount
        }
        for name in nested where !names.contains(name) {
            names.append(name)
        }
        return names.isEmpty ? [technology.rawValue] : names
    }

    /// "Flutter", or "Flutter + Nuxt + Node.js +1" for a multi-stack project.
    var stackLabel: String {
        let names = stackNames
        let named = names.prefix(Self.maximumNamedStacks).joined(separator: " + ")
        let remaining = names.count - Self.maximumNamedStacks
        return remaining > 0 ? "\(named) +\(remaining)" : named
    }

    private static func stackName(frameworks: Set<ProjectFramework>, technology: ProjectTechnology) -> String {
        ProjectFramework.primary(in: frameworks)?.rawValue ?? technology.rawValue
    }
}
