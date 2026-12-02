import SwiftUI

struct ProjectCardView: View {
    let project: ProjectInfo
    let permissionHandler: (any StoragePermissionHandling)?
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ProjectIconView(
                        iconURL: project.iconURL,
                        technology: project.technology,
                        fallback: project.iconFallback,
                        permissionHandler: permissionHandler,
                        size: 40,
                        cornerRadius: AppTheme.Radius.chip
                    )
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name)
                            .font(.headline)
                            .lineLimit(1)
                        Text(project.stackLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(project.stackNames.joined(separator: ", "))
                    }

                    Spacer()

                    ActivityBadge(status: project.activityStatus)
                }

                Divider()

                HStack(spacing: 16) {
                    Label(project.lastModifiedRelative, systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text(StorageFormatting.bytes(project.totalSize))
                        .font(.callout.monospacedDigit().weight(.medium))
                }

                if project.dependencySize > 0 {
                    HStack(spacing: 6) {
                        Text("Dependencies:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(StorageFormatting.bytes(project.dependencySize))
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppTheme.Radius.large, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.Radius.large, style: .continuous)
                    .stroke(isHovering ? Color(hex: project.technology.color).opacity(0.4) : .clear, lineWidth: 1.5)
            }
            .scaleEffect(isHovering ? 1.01 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint("Opens project details")
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityDescription: String {
        "\(project.name), \(project.stackNames.joined(separator: ", ")), \(project.activityStatus.label), "
            + "\(StorageFormatting.bytes(project.totalSize)), modified \(project.lastModifiedRelative)"
    }
}
