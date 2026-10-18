import SwiftUI
import AppKit

struct MediaCategoryView: View {
    let title: String
    let findings: [StorageFinding]
    let emptyStateMessage: String
    let onScan: () -> Void
    let onDelete: ([URL]) async -> CleanupResult
    let permissionHandler: (any StoragePermissionHandling)?
    var canUseProActions = true
    var onRequirePro: () -> Void = {}

    @State private var selectedURLs: Set<URL> = []
    @State private var searchText = ""
    @State private var sortOption: MediaSortOption = .sizeDesc
    @State private var viewMode: MediaViewMode = .grid
    @State private var mediaFilter: MediaFilter = .all
    @State private var cleanupRequest: FileCleanupRequest?
    @State private var isDeleting = false
    @State private var previewURL: URL?
    @State private var visibleRecordLimit = MediaPagination.initialLimit
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    /// Built off the main actor in `loadCatalog()`; `nil` until the first build finishes.
    @State private var catalog: MediaRecordCatalog?
    /// `catalog` narrowed by the current query; recomputed only when the query or catalog changes.
    @State private var filteredRecords: [MediaFileRecord] = []

    private var hasFilePaths: Bool {
        findings.contains { !$0.filePaths.isEmpty }
    }

    private var filePathCount: Int {
        findings.reduce(0) { $0 + $1.filePaths.count }
    }

    private var query: MediaRecordQuery {
        MediaRecordQuery(searchText: searchText, filter: mediaFilter, sortOption: sortOption)
    }

    private var visibleRecords: ArraySlice<MediaFileRecord> {
        filteredRecords.prefix(visibleRecordLimit)
    }

    private var hasMoreRecords: Bool {
        visibleRecordLimit < filteredRecords.count
    }

    private var totalSize: Int64 {
        findings.reduce(0) { $0 + $1.bytes }
    }

    private var selectedTotalSize: Int64 {
        catalog?.totalBytes(of: selectedURLs) ?? 0
    }

    private var titleAccessibilityID: String {
        title
            .lowercased()
            .replacingOccurrences(of: " & ", with: "-")
            .replacingOccurrences(of: " ", with: "-")
    }

    var body: some View {
        Group {
            if !hasFilePaths {
                emptyState
            } else if let catalog {
                mediaContent(catalog: catalog)
            } else {
                RecordsPreparingView(
                    title: "Loading \(title)",
                    message: "File details are read in the background.",
                    accessibilityLabel: "Loading \(title)"
                )
            }
        }
        .navigationTitle(title)
        .navigationSubtitle("\(filePathCount) items · \(StorageFormatting.bytes(totalSize))")
        .accessibilityIdentifier("media-category-\(titleAccessibilityID)")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if !selectedURLs.isEmpty && !isDeleting {
                    Button {
                        requestDeleteConfirmation()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .foregroundStyle(.red)
                }
            }

            ToolbarItem {
                Button {
                    onScan()
                } label: {
                    Label("Scan Now", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command])
                .help("Scan storage locations again")
            }

            ToolbarItem {
                Picker("View", selection: $viewMode) {
                    ForEach(MediaViewMode.allCases, id: \.self) { mode in
                        Label(mode.rawValue, systemImage: mode == .grid ? "square.grid.2x2" : "list.bullet").tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }

            ToolbarItem {
                Menu {
                    Picker("Sort by", selection: $sortOption) {
                        ForEach(MediaSortOption.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .accessibilityLabel("Sort")
                }
            }
        }
            .sheet(item: $cleanupRequest) { request in
            DeleteConfirmationSheet(
                selectedURLs: request.urls,
                totalBytes: request.totalBytes,
                bytesByURL: catalog?.bytesByURL(for: request.urls) ?? [:],
                onDelete: { performDelete(request) },
                onCancel: { cleanupRequest = nil }
            )
        }
        .sheet(isPresented: Binding(
            get: { previewURL != nil },
            set: { if !$0 { previewURL = nil } }
        )) {
            if let url = previewURL {
                MediaPreviewSheet(
                    url: url,
                    permissionHandler: permissionHandler,
                    canRevealInFinder: canUseProActions
                )
            }
        }
        .task(id: findings) {
            await loadCatalog()
        }
        .onChange(of: query) { _, _ in
            refreshFilteredRecords()
            resetPagination()
        }
        .onChange(of: viewMode) { _, _ in resetPagination() }
    }

    private var emptyState: some View {
        EmptyStateView(
            title: "Nothing to clean in \(title)",
            message: emptyStateMessage,
            systemImage: "checkmark.seal.fill",
            tint: AppTheme.mint,
            actionTitle: "Scan Again",
            action: onScan
        )
        .frame(minHeight: 430)
    }

    private func mediaContent(catalog: MediaRecordCatalog) -> some View {
        VStack(spacing: 0) {
            MediaSummaryHeader(
                title: title,
                itemCount: filePathCount,
                totalSize: totalSize,
                imageCount: catalog.imageCount,
                videoCount: catalog.videoCount
            )
            MediaFilterBar(searchText: $searchText, mediaFilter: $mediaFilter)
            if isDeleting {
                ProgressView("Moving selected media…")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            MediaSelectionBar(
                selectedCount: selectedURLs.count,
                selectedTotalSize: selectedTotalSize,
                filteredCount: filteredRecords.count,
                isSelectionEmpty: selectedURLs.isEmpty,
                onToggleAll: toggleAll
            )
            .disabled(isDeleting)

            if viewMode == .grid {
                gridContent.disabled(isDeleting)
            } else {
                listContent.disabled(isDeleting)
            }
        }
    }

    private var gridContent: some View {
        ScrollView {
            LazyVGrid(columns: [
                GridItem(.adaptive(minimum: 116, maximum: 150), spacing: 14)
            ], spacing: 18) {
                ForEach(visibleRecords) { record in
                    MediaGridItem(
                        url: record.url,
                        size: record.size,
                        isSelected: selectedURLs.contains(record.url),
                        onToggle: { toggle(record.url) },
                        onPreview: { previewURL = record.url },
                        permissionHandler: permissionHandler,
                        canRevealInFinder: canUseProActions
                    )
                }

                if hasMoreRecords {
                    MediaPaginationFooter(
                        visibleCount: visibleRecords.count,
                        totalCount: filteredRecords.count,
                        onLoadMore: loadMoreRecords
                    )
                    .gridCellColumns(2)
                }
            }
            .padding(20)
        }
    }

    private var listContent: some View {
        List {
            ForEach(visibleRecords) { record in
                MediaListRow(
                    url: record.url,
                    size: record.size,
                    modificationDate: record.modificationDate,
                    isSelected: selectedURLs.contains(record.url),
                    onToggle: { toggle(record.url) },
                    onPreview: { previewURL = record.url },
                    permissionHandler: permissionHandler,
                    canRevealInFinder: canUseProActions
                )
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
            }

            if hasMoreRecords {
                MediaPaginationFooter(
                    visibleCount: visibleRecords.count,
                    totalCount: filteredRecords.count,
                    onLoadMore: loadMoreRecords
                )
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            }
        }
        .listStyle(.plain)
    }

}

private extension MediaCategoryView {
    func toggleAll() {
        if selectedURLs.isEmpty {
            selectedURLs = Set(filteredRecords.map(\.url))
        } else {
            selectedURLs.removeAll()
        }
    }

    func toggle(_ url: URL) {
        if selectedURLs.contains(url) {
            selectedURLs.remove(url)
        } else {
            selectedURLs.insert(url)
        }
    }

    func requestDeleteConfirmation() {
        guard canUseProActions else {
            onRequirePro()
            return
        }
        guard !isDeleting else { return }
        cleanupRequest = FileCleanupRequest(urls: selectedURLs, totalBytes: selectedTotalSize)
    }

    private func performDelete(_ request: FileCleanupRequest) {
        guard !isDeleting else { return }
        cleanupRequest = nil
        isDeleting = true
        Task { @MainActor in
            let result = await onDelete(request.urls)
            selectedURLs.subtract(result.deletedItems.map(\.originalURL))
            isDeleting = false
        }
    }

    func loadCatalog() async {
        let findings = findings
        let loaded = await Task.detached(priority: .utility) {
            MediaRecordCatalog.build(from: findings)
        }.value
        guard !Task.isCancelled else { return }

        catalog = loaded
        selectedURLs.formIntersection(loaded.urls)
        refreshFilteredRecords()
    }

    func refreshFilteredRecords() {
        filteredRecords = query.apply(to: catalog?.records ?? [])
    }

    func resetPagination() {
        visibleRecordLimit = MediaPagination.initialLimit
    }

    func loadMoreRecords() {
        guard hasMoreRecords else { return }
        visibleRecordLimit = min(visibleRecordLimit + MediaPagination.pageSize, filteredRecords.count)
    }
}

private enum MediaPagination {
    static let initialLimit = 60
    static let pageSize = 60
}
