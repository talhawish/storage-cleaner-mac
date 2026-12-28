import SwiftUI

/// Says which projects Quick Clean left alone and why, so a missing build folder never looks like a
/// scan that failed to find it.
struct QuickCleanProjectsInUse: View {
    let projects: [URL]

    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(projects, id: \.self) { project in
                    Text(project.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(project.path)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(
                    "Their builds were left alone because a program is running in them or they changed "
                        + "in the last \(Self.windowDescription). Scan again when you're done."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .cardSurface()
        .accessibilityIdentifier("quick-clean-projects-in-use")
    }

    private var title: String {
        projects.count == 1 ? "1 project is in use" : "\(projects.count) projects are in use"
    }

    private static let windowDescription = Duration.seconds(ProjectBuildOutputDiscovery.defaultInUseWindow)
        .formatted(.units(allowed: [.hours], width: .wide))
}
