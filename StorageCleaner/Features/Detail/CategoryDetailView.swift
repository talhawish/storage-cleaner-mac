import SwiftUI

struct CategoryDetailView: View {
    let finding: StorageFinding
    let onDelete: ([URL]) async -> CleanupResult
    var canUseProActions = true
    var onRequirePro: () -> Void = {}

    @State private var selectedURLs: Set<URL> = []
    @State private var searchText = ""
    @State private var sortOption: SortOption = .sizeDesc
    @State private var cleanupRequest: FileCleanupRequest?
    @State private var isDeleting = false
    @State private var showInfo = false
    @State private var fileMetadata: [URL: DetailFileMetadata] = [:]
    @State private var openableURLs: Set<URL> = []
    @State private var directoryStack: [DetailDirectoryLevel] = []
    @State private var removedURLs: Set<URL> = []
    /// Filtered + sorted rows, recomputed only when `listing` changes; `nil` before the first pass.
    @State private var listingResult: DetailURLListing.Result?
    /// The row whose children are being listed, so a double click cannot push twice.
    @State private var openingURL: URL?
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    enum SortOption: String, CaseIterable {
        case sizeDesc = "Largest First"
        case sizeAsc = "Smallest First"
        case nameAsc = "Name A–Z"
        case nameDesc = "Name Z–A"
        case dateAsc = "Oldest First"
        case dateDesc = "Newest First"

        var systemImage: String {
            switch self {
            case .sizeDesc: "arrow.down"
            case .sizeAsc: "arrow.up"
            case .nameAsc: "textformat"
            case .nameDesc: "textformat.alt"
            case .dateAsc: "calendar"
            case .dateDesc: "calendar.badge.clock"
            }
        }
    }

    /// URLs at the current level, before removals. Unchanged levels share array storage, so
    /// comparing this for `.task(id:)` on every render is cheap.
    private var levelURLs: [URL] {
        directoryStack.last?.urls ?? finding.filePaths
    }

    private var listing: DetailURLListing {
        DetailURLListing(
            urls: levelURLs,
            removedURLs: removedURLs,
            searchText: searchText,
            sortOption: sortOption,
            metadata: fileMetadata,
            scanBytes: finding.pathBytes
        )
    }

    private var currentLevelTitle: String {
        directoryStack.last?.title ?? finding.kind.title
    }

    private var totalSelectedBytes: Int64 {
        let pathBytes = finding.pathBytes
        return selectedURLs.reduce(Int64(0)) { total, url in
            total + (DetailMetadataLoader.knownBytes(for: url, loaded: fileMetadata, scanBytes: pathBytes) ?? 0)
        }
    }

    private func allSelected(in visibleURLs: [URL]) -> Bool {
        !visibleURLs.isEmpty && visibleURLs.allSatisfy { selectedURLs.contains($0) }
    }

    var body: some View {
        Group {
            if finding.filePaths.isEmpty {
                emptyState
            } else if let listingResult {
                detailContent(listingResult)
            } else {
                RecordsPreparingView(
                    title: "Loading files",
                    message: "File details are read in the background.",
                    accessibilityLabel: "Loading \(finding.kind.title) files"
                )
            }
        }
        .navigationTitle(finding.kind.title)
        .navigationSubtitle(finding.kind.summary)
        .accessibilityIdentifier("category-detail-\(finding.kind.rawValue)")
        .toolbar {
            toolbarContent(visibleURLs: listingResult?.urls ?? [])
        }
        .sheet(item: $cleanupRequest) { request in
            DeleteConfirmationSheet(
                selectedURLs: request.urls,
                totalBytes: request.totalBytes,
                bytesByURL: DetailMetadataLoader.knownBytesByURL(
                    for: request.urls,
                    loaded: fileMetadata,
                    scanBytes: finding.pathBytes
                ),
                onDelete: { performDelete(request) },
                onCancel: { cleanupRequest = nil }
            )
        }
        .sheet(isPresented: $showInfo) {
            CategoryInfoSheet(finding: finding)
        }
        .onChange(of: listing, initial: true) { _, listing in
            listingResult = listing.result()
        }
        // Keyed on the level's URLs only: deletions shrink the list but never add rows to load.
        .task(id: levelURLs) {
            await loadFileMetadata()
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(visibleURLs: [URL]) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if !selectedURLs.isEmpty && !isDeleting {
                Button {
                    requestDeleteConfirmation()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .foregroundStyle(.red)
                .help("Delete \(selectedURLs.count) selected items")
                .accessibilityHint("Asks for confirmation, then cleans up the selected items")
            }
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
                    .accessibilityHidden(true)
            }
            .help("Sort files")
            .accessibilityLabel("Sort files")
        }

        ToolbarItem {
            Menu {
                selectionMenuItems(visibleURLs: visibleURLs)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityHidden(true)
            }
            .accessibilityLabel("More actions")
        }
    }

    @ViewBuilder
    private func selectionMenuItems(visibleURLs: [URL]) -> some View {
        Button {
            selectedURLs = Set(visibleURLs)
        } label: {
            Label("Select Visible", systemImage: "checkmark.circle")
        }
        .disabled(allSelected(in: visibleURLs))

        Button {
            selectedURLs.removeAll()
        } label: {
            Label("Deselect All", systemImage: "circle.dashed")
        }
        .disabled(selectedURLs.isEmpty)

        Divider()

        Button {
            showInfo = true
        } label: {
            Label("About This Category", systemImage: "info.circle")
        }
    }

    private func toggle(_ url: URL) {
        if selectedURLs.contains(url) {
            selectedURLs.remove(url)
        } else {
            selectedURLs.insert(url)
        }
    }

    private func requestDeleteConfirmation() {
        guard canUseProActions else {
            onRequirePro()
            return
        }
        cleanupRequest = FileCleanupRequest(urls: selectedURLs, totalBytes: totalSelectedBytes)
    }

    private func performDelete(_ request: FileCleanupRequest) {
        guard !isDeleting else { return }
        cleanupRequest = nil
        isDeleting = true
        Task { @MainActor in
            let result = await onDelete(request.urls)
            let deleted = Set(result.deletedItems.map(\.originalURL))
            removedURLs.formUnion(deleted)
            selectedURLs.subtract(deleted)
            isDeleting = false
        }
    }

    /// Lists the row's children on demand, off the main actor, then drills in.
    private func openDirectoryLevel(for url: URL) {
        guard openingURL == nil else { return }
        openingURL = url
        let includesHiddenFiles = DetailDirectoryChildren.includesHiddenFiles(for: finding.kind)
        Task { @MainActor in
            let level = await Task.detached(priority: .userInitiated) {
                DetailDirectoryChildren.level(for: url, includingHiddenFiles: includesHiddenFiles)
            }.value
            openingURL = nil
            guard let level else {
                openableURLs.remove(url)
                return
            }
            directoryStack.append(level)
            selectedURLs.removeAll()
            searchText = ""
        }
    }

    private func popDirectoryLevel() {
        guard !directoryStack.isEmpty else { return }
        directoryStack.removeLast()
        selectedURLs.removeAll()
        searchText = ""
    }

    /// Loads metadata for rows not loaded yet, merging each batch as it arrives so sizes and
    /// sort order fill in progressively. Rows already loaded (e.g. after a deletion) are skipped.
    private func loadFileMetadata() async {
        let pathBytes = finding.pathBytes
        let pending = DetailMetadataLoader.pendingURLs(in: levelURLs, loaded: fileMetadata, scanBytes: pathBytes)
        guard !pending.isEmpty else { return }

        let findingKind = finding.kind
        let includesHiddenFiles = DetailDirectoryChildren.includesHiddenFiles(for: findingKind)
        let batches = DetailMetadataLoader.batches(for: pending) { url in
            DetailLoadedItem.load(
                for: url,
                precomputedBytes: pathBytes[url],
                findingKind: findingKind,
                includingHiddenFiles: includesHiddenFiles
            )
        }
        for await batch in batches {
            guard !Task.isCancelled else { return }
            fileMetadata.merge(batch.mapValues(\.metadata), uniquingKeysWith: { _, new in new })
            openableURLs.subtract(batch.keys)
            openableURLs.formUnion(batch.compactMap { $0.value.isOpenable ? $0.key : nil })
        }
    }
}

// MARK: - Sections

/// View-section builders live in an extension so the main type body stays
/// under SwiftLint's type-body cap; same-file placement keeps access to the
/// view's private state.
extension CategoryDetailView {
    private func detailContent(_ result: DetailURLListing.Result) -> some View {
        let visibleURLs = result.urls
        return VStack(spacing: 0) {
            detailHeader

            Divider()

            SearchField(text: $searchText, prompt: "Search files…")
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

            if isDeleting {
                ProgressView("Moving selected files…")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            selectionBar(visibleURLs: visibleURLs, levelCount: result.levelCount)
                .disabled(isDeleting)

            if visibleURLs.isEmpty, !searchText.isEmpty {
                SearchResultsEmptyState(
                    itemLabel: "files",
                    searchText: searchText,
                    onClear: { searchText = "" }
                )
            } else if visibleURLs.isEmpty {
                EmptyStateView(
                    title: "No files remain",
                    message: "Everything in this category has been cleaned up.",
                    systemImage: "checkmark.seal.fill",
                    tint: AppTheme.mint
                )
            } else {
                fileList(rows: result.rows)
                    .disabled(isDeleting)
            }
        }
    }

    private var detailHeader: some View {
        HStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: AppTheme.Radius.large, style: .continuous)
                    .fill(AppTheme.color(for: finding.domain).opacity(0.12))
                    .frame(width: 64, height: 64)

                Image(systemName: finding.domain.symbolName)
                    .font(AppTheme.Typography.heroIcon)
                    .foregroundStyle(AppTheme.color(for: finding.domain))
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(finding.kind.title)
                        .font(.title2.weight(.semibold))
                    StatusBadge(safety: finding.safety)
                }
                Text(finding.kind.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                Text(StorageFormatting.bytes(finding.bytes))
                    .font(AppTheme.Typography.statValue)
                    .contentTransition(.numericText())
                Text("\(StorageFormatting.items(finding.itemCount)) items")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .background(.ultraThinMaterial)
    }

    private func selectionBar(visibleURLs: [URL], levelCount: Int) -> some View {
        HStack(spacing: 12) {
            if !directoryStack.isEmpty {
                directoryBreadcrumb
            }

            selectVisibleButton(visibleURLs: visibleURLs)

            if !selectedURLs.isEmpty {
                selectionSummary
            }

            Spacer()

            Text("\(visibleURLs.count) of \(levelCount) items")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selectedURLs.count)
    }

    @ViewBuilder private var directoryBreadcrumb: some View {
        Button {
            popDirectoryLevel()
        } label: {
            Label("Back", systemImage: "chevron.left")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.plain)
        .help("Back to parent folder")

        Divider().frame(height: 16)

        Text(currentLevelTitle)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func selectVisibleButton(visibleURLs: [URL]) -> some View {
        let allVisibleSelected = allSelected(in: visibleURLs)
        return Button {
            if allVisibleSelected {
                for url in visibleURLs { selectedURLs.remove(url) }
            } else {
                for url in visibleURLs { selectedURLs.insert(url) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: allVisibleSelected ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(allVisibleSelected ? AppTheme.accent : .secondary)
                    .accessibilityHidden(true)
                Text(allVisibleSelected ? "Deselect Visible" : "Select Visible")
                    .font(.subheadline.weight(.medium))
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var selectionSummary: some View {
        Divider().frame(height: 16)

        Text("\(selectedURLs.count) selected")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AppTheme.accent)
            .contentTransition(.numericText())

        Text(StorageFormatting.bytes(totalSelectedBytes))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .contentTransition(.numericText())
    }

    private func fileList(rows: [IdentifiedURLRow]) -> some View {
        List {
            ForEach(rows) { row in
                let url = row.url
                FileRowView(
                    url: url,
                    isSelected: selectedURLs.contains(url),
                    pathDisplayMode: .fullPath,
                    findingKind: finding.kind,
                    metadata: fileMetadata[url],
                    precomputedBytes: finding.pathBytes[url],
                    canOpen: openableURLs.contains(url),
                    canRevealInFinder: canUseProActions,
                    // This view loads metadata for every row in bounded batches; a per-row load
                    // would re-measure the same folders concurrently.
                    loadsMissingMetadata: false,
                    onToggle: { toggle(url) },
                    onOpen: { openDirectoryLevel(for: url) }
                )
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
            }
        }
        .listStyle(.plain)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: rows.count)
    }

    private var emptyState: some View {
        EmptyStateView(
            title: "No files in this category",
            message: "No individual file paths were captured for this category during the scan.",
            systemImage: finding.domain.symbolName,
            tint: AppTheme.color(for: finding.domain)
        )
        .navigationTitle(finding.kind.title)
    }
}
