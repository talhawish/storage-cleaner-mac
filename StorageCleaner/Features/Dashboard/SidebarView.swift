import SwiftUI

struct SidebarView: View {
    @Binding var selection: SidebarItem?
    /// `nil` when no scan is running.
    let scanProgress: Double?
    let isDockerInstalled: Bool

    var body: some View {
        List(selection: $selection) {
            Section("Navigate") {
                SidebarRow(section: .overview)
                SidebarRow(section: .projectActivity)
                SidebarRow(section: .apps)
            }

            Section("Developer") {
                SidebarRow(section: .developerStorage)
                if isDockerInstalled {
                    SidebarRow(section: .docker)
                }
                SidebarRow(section: .simulatorsEmulators)
                SidebarRow(section: .cliPrograms)
            }

            Section("AI & ML") {
                SidebarRow(section: .aiModels)
            }

            Section("Media") {
                SidebarRow(section: .largeFiles)
                SidebarRow(section: .leftovers)
                SidebarRow(section: .screenshotsAndRecordings)
                SidebarRow(section: .duplicates)
            }

            Section("System") {
                SidebarRow(section: .largeFolders)
                SidebarRow(section: .systemJunk)
            }

            Section("Manage") {
                SidebarRow(section: .cleanupHistory)
                SidebarRow(section: .settings)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(AppTheme.appBackground)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                if let scanProgress {
                    SidebarScanStatus(progress: scanProgress) { selection = .section(.overview) }
                    Divider()
                }
                HStack(spacing: 8) {
                    Image(systemName: "shield.checkered")
                        .foregroundStyle(AppTheme.mint)
                        .font(.system(size: 11))
                        .accessibilityHidden(true)
                    Text("Nothing is deleted automatically")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(AppTheme.appBackground)
        }
    }
}

private struct SidebarRow: View {
    let section: AppSection

    var body: some View {
        Label(section.title, systemImage: section.symbolName)
            .tag(SidebarItem.section(section))
            .accessibilityIdentifier("sidebar-\(section.rawValue)")
    }
}
