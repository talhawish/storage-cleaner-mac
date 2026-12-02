import Foundation
import XCTest
@testable import StorageCleaner

/// Multi-stack folders (a Flutter app with a Nuxt dashboard and Node functions, or a JavaScript
/// monorepo holding a Flutter mobile app) must name every stack, root first.
final class ProjectStackLabelTests: XCTestCase {
    func testFlutterRootKeepsItsIdentityAndListsNestedStacks() {
        let project = makeProject(technology: .flutter, components: [
            component("landing", .nodeJS, [.nuxt, .vue]),
            component("functions", .nodeJS, []),
            component("admin", .nodeJS, [.nuxt, .vue])
        ])

        XCTAssertEqual(project.iconFallback, .flutter)
        XCTAssertEqual(project.stackNames, ["Flutter", "Nuxt", "Node.js"], "Root first, then by count")
        XCTAssertEqual(project.stackLabel, "Flutter + Nuxt + Node.js")
    }

    func testBareJavaScriptWorkspaceIsNamedByItsApps() {
        let project = makeProject(technology: .nodeJS, components: [
            component("webapp", .nodeJS, [.nuxt, .vue]),
            component("mobile", .flutter, [])
        ])

        XCTAssertEqual(project.iconFallback, .nuxt)
        XCTAssertEqual(project.stackNames, ["Flutter", "Nuxt"], "Workspace tooling root adds no stack")
    }

    func testLabelCollapsesStacksBeyondTheLimit() {
        let project = makeProject(technology: .flutter, components: [
            component("api", .python, [.fastAPI]),
            component("web", .nodeJS, [.nextJS, .react]),
            component("admin", .nodeJS, [.nuxt, .vue]),
            component("functions", .nodeJS, [])
        ])

        XCTAssertEqual(project.stackLabel, "Flutter + FastAPI + Next.js +2")
    }

    func testSingleStackProjectUsesItsTechnology() {
        let project = makeProject(technology: .rust, components: [])

        XCTAssertEqual(project.stackLabel, "Rust")
    }

    private func makeProject(technology: ProjectTechnology, components: [ProjectComponentInfo]) -> ProjectInfo {
        ProjectInfo(
            name: "app",
            path: URL(fileURLWithPath: "/tmp/app"),
            technology: technology,
            components: components,
            lastModifiedDate: .now,
            totalSize: 1,
            childProjectCount: components.count,
            dependencySize: 0
        )
    }

    private func component(
        _ name: String,
        _ technology: ProjectTechnology,
        _ frameworks: Set<ProjectFramework>
    ) -> ProjectComponentInfo {
        ProjectComponentInfo(
            name: name,
            path: URL(fileURLWithPath: "/tmp/app/\(name)"),
            technology: technology,
            technologies: [technology],
            frameworks: frameworks
        )
    }
}
