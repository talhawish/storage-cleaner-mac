import SwiftUI

struct CLIProgramsView: View {
    let model: CLIProgramsViewModel
    let findings: [StorageFinding]
    let emptyStateMessage: String
    let onScan: () -> Void
    let onRemove: ([URL]) async -> CleanupResult
    var canUseProActions = true
    var onRequirePro: () -> Void = {}

    @State private var selectedURLs: Set<URL> = []
    @State private var searchText = ""
    @State private var sortOption: SortOption = .sizeDesc
    @State private var detailProgram: CLIProgram?
    @State private var cleanupRequest: FileCleanupRequest?
    @State private var isRemoving = false
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    enum SortOption: String, CaseIterable {
        case sizeDesc = "Largest First"
        case nameAsc = "Name A–Z"

        var systemImage: String {
            switch self {
            case .sizeDesc: "arrow.down"
            case .nameAsc: "textformat"
            }
        }
    }

    private var allPrograms: [CLIProgram] { model.programs }
    private var sizes: [URL: Int64] { model.sizes }

    private var totalText: String {
        model.totalBytes.map(StorageFormatting.bytes) ?? "Measuring…"
    }

    private var filteredPrograms: [CLIProgram] {
        guard !searchText.isEmpty else { return allPrograms }
        return allPrograms.filter { program in
            program.displayName.localizedCaseInsensitiveContains(searchText)
                || program.subtitle.localizedCaseInsensitiveContains(searchText)
                || program.url.path.localizedCaseInsensitiveContains(searchText)
        }
    }

    /// Programs grouped into sections, ordered by category then sort option.
    private var sections: [(category: CLIProgramCategory, programs: [CLIProgram])] {
        let grouped = Dictionary(grouping: filteredPrograms, by: \.category)
        return grouped.keys
            .sorted { $0.sortIndex < $1.sortIndex }
            .map { category in
                (category, sorted(grouped[category] ?? []))
            }
    }

    private var selectedBytes: Int64 {
        selectedURLs.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
    }

    private var allVisibleSelected: Bool {
        !filteredPrograms.isEmpty && filteredPrograms.allSatisfy { selectedURLs.contains($0.url) }
    }

    var body: some View {
        Group {
            if model.isLoading && allPrograms.isEmpty {
                loadingState
            } else if model.wasStopped {
                ScanStoppedView(action: model.reload)
            } else if allPrograms.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle("CLI Programs & Toolchains")
        .navigationSubtitle("\(allPrograms.count) programs · \(totalText)")
        .accessibilityIdentifier("cli-programs-root")
        .toolbar { toolbarContent }
        .onAppear { model.refresh() }
        .onChange(of: rootsKey, initial: false) { _, _ in model.reload() }
        .onChange(of: allPrograms.map(\.url)) { _, urls in selectedURLs.formIntersection(urls) }
        .sheet(item: $cleanupRequest) { request in
            DeleteConfirmationSheet(
                selectedURLs: request.urls,
                totalBytes: request.totalBytes,
                mode: .cliPrograms,
                onDelete: { performRemoval(request) },
                onCancel: { cleanupRequest = nil }
            )
        }
        .sheet(item: $detailProgram) { program in
            CLIProgramDetailSheet(
                program: program,
                size: sizes[program.url],
                canRevealInFinder: canUseProActions
            )
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if !selectedURLs.isEmpty && !isRemoving {
                Button {
                    requestDeleteConfirmation()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .foregroundStyle(.red)
                .help("Delete \(selectedURLs.count) selected items")
            }
        }

        ToolbarItem {
            Button {
                onScan()
            } label: {
                Label("Scan Now", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: [.command])
            .help("Scan CLI tool locations again")
        }

        ToolbarItem {
            Menu {
                Picker("Sort by", selection: $sortOption) {
                    ForEach(SortOption.allCases, id: \.self) { option in
                        Label(option.rawValue, systemImage: option.systemImage).tag(option)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .accessibilityLabel("Sort")
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header

            Divider()

            SearchField(text: $searchText, prompt: "Search tools…")
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

            if isRemoving {
                ProgressView("Removing selected tools…")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            selectionBar

            if filteredPrograms.isEmpty, !searchText.isEmpty {
                SearchResultsEmptyState(
                    itemLabel: "tools",
                    searchText: searchText,
                    onClear: { searchText = "" }
                )
            } else {
                programList
            }
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: AppTheme.Radius.large, style: .continuous)
                    .fill(AppTheme.teal.opacity(0.12))
                    .frame(width: 64, height: 64)

                Image(systemName: "terminal.fill")
                    .font(AppTheme.Typography.heroIcon)
                    .foregroundStyle(AppTheme.teal)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("CLI Programs & Toolchains")
                    .font(.title2.weight(.semibold))
                Text(AppSandbox.isActive
                    ? "Version managers and command-line tools. App Store apps can't read Homebrew packages."
                    : "Homebrew, version managers, and installed command-line toolchains")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                Text(totalText)
                    .font(AppTheme.Typography.statValue)
                    .contentTransition(.numericText())
                Text("\(allPrograms.count) tools")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .background(.ultraThinMaterial)
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Button {
                toggleAllVisible()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: allVisibleSelected ? "checkmark.circle.fill" : "circle.dashed")
                        .foregroundStyle(allVisibleSelected ? AppTheme.accent : .secondary)
                        .accessibilityHidden(true)
                    Text(allVisibleSelected ? "Deselect All" : "Select All")
                        .font(.subheadline.weight(.medium))
                }
            }
            .buttonStyle(.plain)

            if !selectedURLs.isEmpty {
                Divider().frame(height: 16)

                Text("\(selectedURLs.count) selected")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .contentTransition(.numericText())

                Text(StorageFormatting.bytes(selectedBytes))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            Spacer()

            Text("\(filteredPrograms.count) of \(allPrograms.count) tools")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selectedURLs.count)
        .disabled(isRemoving)
    }

    private var programList: some View {
        List {
            ForEach(sections, id: \.category) { section in
                Section {
                    ForEach(section.programs) { program in
                        CLIProgramRow(
                            program: program,
                            size: sizes[program.url],
                            isSelected: selectedURLs.contains(program.url),
                            onToggle: { toggle(program.url) },
                            onInfo: { detailProgram = program }
                        )
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                    }
                } header: {
                    HStack {
                        Text(section.category.title)
                        Spacer()
                        if !sizes.isEmpty {
                            Text(StorageFormatting.bytes(sectionBytes(section.programs)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: filteredPrograms.count)
        .disabled(isRemoving)
    }

    private var emptyState: some View {
        EmptyStateView(
            title: "No CLI programs to clean",
            message: emptyStateMessage,
            systemImage: "checkmark.seal.fill",
            tint: AppTheme.mint,
            actionTitle: "Scan Again",
            action: onScan
        )
        .frame(minHeight: 430)
    }

    private var loadingState: some View {
        ScanningLoaderView(
            title: "Reading installed programs",
            subtitle: "Discovering Homebrew, version managers, global npm packages, and standalone binaries.",
            progress: nil,
            scanners: [
                ScannerLoaderItem(
                    id: "cli-discovery",
                    title: "Installed programs",
                    state: .scanning,
                    itemsScanned: 0,
                    message: "Reading brew, fnm, nvm, and binary paths",
                    systemImage: "terminal.fill",
                    tint: AppTheme.teal
                ),
                ScannerLoaderItem(
                    id: "cli-sizing",
                    title: "On-disk sizes",
                    state: .pending,
                    itemsScanned: 0,
                    message: "Measuring after discovery",
                    systemImage: "internaldrive",
                    tint: .secondary
                )
            ],
            cancelAction: model.stop
        )
    }

}

// MARK: - Helpers

private extension CLIProgramsView {
    /// Stable identity for the loading task so it re-runs when the scanned roots change.
    var rootsKey: String {
        findings.flatMap(\.filePaths).map(\.path).sorted().joined(separator: "|")
    }

    func sectionBytes(_ programs: [CLIProgram]) -> Int64 {
        programs.reduce(Int64(0)) { $0 + (sizes[$1.url] ?? 0) }
    }

    func sorted(_ programs: [CLIProgram]) -> [CLIProgram] {
        switch sortOption {
        case .sizeDesc:
            programs.sorted { (sizes[$0.url] ?? 0) > (sizes[$1.url] ?? 0) }
        case .nameAsc:
            programs.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }

    func toggle(_ url: URL) {
        if selectedURLs.contains(url) {
            selectedURLs.remove(url)
        } else {
            selectedURLs.insert(url)
        }
    }

    func toggleAllVisible() {
        if allVisibleSelected {
            for program in filteredPrograms { selectedURLs.remove(program.url) }
        } else {
            for program in filteredPrograms { selectedURLs.insert(program.url) }
        }
    }

    func requestDeleteConfirmation() {
        guard canUseProActions else {
            onRequirePro()
            return
        }
        guard !isRemoving else { return }
        cleanupRequest = FileCleanupRequest(urls: selectedURLs, totalBytes: selectedBytes)
    }

    func performRemoval(_ request: FileCleanupRequest) {
        guard !isRemoving else { return }
        cleanupRequest = nil
        isRemoving = true
        Task { @MainActor in
            let result = await onRemove(request.urls)
            selectedURLs.subtract(result.deletedItems.map(\.originalURL))
            isRemoving = false
            model.reload()
        }
    }
}
