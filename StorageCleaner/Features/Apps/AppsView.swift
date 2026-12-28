import SwiftUI

struct AppsView: View {
    let viewModel: AppsViewModel
    var canUseProActions = true
    var onRequirePro: () -> Void = {}

    @State private var searchText = ""
    @State private var sortOption: SortOption = .sizeDesc
    @State private var appToDelete: AppItem?

    enum SortOption: String, CaseIterable {
        case sizeDesc = "Largest First"
        case sizeAsc = "Smallest First"
        case nameAsc = "Name A–Z"
        case nameDesc = "Name Z–A"
    }

    private var filteredApps: [AppItem] {
        let list = viewModel.apps
        let searched: [AppItem]
        if searchText.isEmpty {
            searched = list
        } else {
            searched = list.filter {
                $0.name.localizedCaseInsensitiveContains(searchText)
                    || $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
            }
        }
        return sortedApps(from: searched)
    }

    var body: some View {
        Group {
            switch viewModel.state {
            case .loading: loadingView
            case .permissionRequired: applicationsAccessState
            case .stopped: ScanStoppedView(action: viewModel.rescan)
            case .loaded where viewModel.apps.isEmpty: emptyState
            case .loaded: appList
            }
        }
        .navigationTitle("Applications")
        .navigationSubtitle(viewModel.apps.isEmpty ? "" : "\(viewModel.apps.count) apps installed")
        .accessibilityIdentifier("applications-root")
        .toolbar {
            toolbarContent
        }
        .onAppear { viewModel.refresh() }
        .sheet(item: $appToDelete) { app in
            DeleteAppConfirmationSheet(
                app: app,
                onUninstall: {
                    try await viewModel.uninstall(app)
                },
                onCancel: { appToDelete = nil }
            )
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem {
            Menu {
                Picker("Sort by", selection: $sortOption) {
                    ForEach(SortOption.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .accessibilityHidden(true)
            }
            .help("Sort apps")
            .accessibilityLabel("Sort apps")
        }

        ToolbarItem {
            Button {
                viewModel.rescan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .accessibilityHidden(true)
            }
            .help("Rescan applications")
            .accessibilityLabel("Rescan applications")
        }
    }

    private var loadingView: some View {
        ScanningLoaderView(
            title: "Scanning applications",
            subtitle: "Reading /Applications and ~/Applications to inventory every installed app and its size.",
            progress: nil,
            scanners: [
                ScannerLoaderItem(
                    id: "system-applications",
                    title: "System Applications",
                    state: .scanning,
                    itemsScanned: 0,
                    message: "/Applications",
                    systemImage: "macwindow.on.rectangle",
                    tint: AppTheme.accent
                ),
                ScannerLoaderItem(
                    id: "user-applications",
                    title: "User Applications",
                    state: .scanning,
                    itemsScanned: 0,
                    message: "~/Applications",
                    systemImage: "person.fill",
                    tint: AppTheme.violet
                )
            ],
            cancelAction: viewModel.stop
        )
    }

    private var emptyState: some View {
        EmptyStateView(
            title: "No Applications",
            message: "No applications were found in /Applications or ~/Applications.",
            systemImage: "app.badge",
            tint: AppTheme.accent
        )
    }

    private var appList: some View {
        VStack(spacing: 0) {
            SearchField(text: $searchText, prompt: "Search apps…")
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

            statsBar

            if filteredApps.isEmpty, !searchText.isEmpty {
                SearchResultsEmptyState(
                    itemLabel: "applications",
                    searchText: searchText,
                    onClear: { searchText = "" }
                )
            } else {
                List {
                    Section {
                        ForEach(filteredApps) { app in
                            AppRowView(
                                app: app,
                                onReveal: { viewModel.revealInFinder(app) },
                                onUninstall: { requestUninstall(app) },
                                canUseProActions: canUseProActions
                            )
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var applicationsAccessState: some View {
        EmptyStateView(
            title: "Applications access required",
            message: "Choose /Applications so Storage Cleaner can inventory installed apps without "
                + "guessing about app data.",
            systemImage: "lock.app.dashed",
            tint: AppTheme.accent,
            actionTitle: "Grant Applications Access",
            action: viewModel.rescan
        )
    }

    private var statsBar: some View {
        HStack(spacing: 12) {
            Text("Total: \(StorageFormatting.bytes(viewModel.totalBytes))")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Spacer()

            Text("\(filteredApps.count) of \(viewModel.apps.count) apps")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private func requestUninstall(_ app: AppItem) {
        guard canUseProActions else {
            onRequirePro()
            return
        }
        appToDelete = app
    }

    private func sortedApps(from list: [AppItem]) -> [AppItem] {
        switch sortOption {
        case .sizeDesc: list.sorted { $0.sizeBytes > $1.sizeBytes }
        case .sizeAsc: list.sorted { $0.sizeBytes < $1.sizeBytes }
        case .nameAsc: list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .nameDesc: list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        }
    }
}
