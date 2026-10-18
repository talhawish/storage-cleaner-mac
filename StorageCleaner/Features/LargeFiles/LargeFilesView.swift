import SwiftUI

struct LargeFilesView: View {
    let findings: [StorageFinding]
    let onScan: () -> Void
    let onDelete: ([URL]) async -> CleanupResult
    let permissionHandler: (any StoragePermissionHandling)?
    var canUseProActions = true
    var onRequirePro: () -> Void = {}

    @AppStorage(LargeFileThreshold.storageKey)
    private var largeFileThresholdMB = LargeFileThreshold.defaultMegabytes
    @State private var locationFilter: LargeFileLocationFilter = .all
    @State private var selectedURLs: Set<URL> = []
    @State private var cleanupRequest: FileCleanupRequest?
    @State private var isDeleting = false
    @State private var previewURL: URL?
    @State private var allLargeFileRecords: [FindingFileRecord] = []
    @State private var isLoadingRecords = false
    /// Filtered + sorted view of `allLargeFileRecords`; refreshed only when the records,
    /// location, or threshold change.
    @State private var listing = LargeFileListing.empty

    private var threshold: LargeFileThreshold {
        LargeFileThreshold(rawValue: largeFileThresholdMB) ?? .hundredMB
    }

    private var thresholdBytes: Int64 { threshold.bytes }
    private var hasScannedPaths: Bool { findings.contains { !$0.filePaths.isEmpty } }
    private var loadedLargeFileRecords: [FindingFileRecord] { hasScannedPaths ? allLargeFileRecords : [] }
    private var isPreparingRecords: Bool { hasScannedPaths && (isLoadingRecords || loadedLargeFileRecords.isEmpty) }

    private var totalSelectedBytes: Int64 {
        FindingFileRecordBuilder.totalSelectedBytes(selectedURLs: selectedURLs, records: loadedLargeFileRecords)
    }

    var body: some View {
        Group {
            if isPreparingRecords {
                RecordsPreparingView(
                    title: "Calculating file sizes",
                    message: "Large folders are measured in the background before filtering.",
                    accessibilityLabel: "Calculating large file sizes"
                )
            } else if allLargeFileRecords.isEmpty {
                EmptyStateView(
                    title: "Nothing to clean here",
                    message: "No review-safe large files turned up in the selected locations. "
                        + "Lower the minimum size to see more, or scan again to refresh.",
                    systemImage: "checkmark.seal.fill",
                    tint: AppTheme.mint,
                    actionTitle: "Scan Again",
                    action: onScan
                )
            } else {
                largeFilesContent
            }
        }
        .navigationTitle("Large Files")
        .navigationSubtitle("\(listing.records.count) items · \(StorageFormatting.bytes(listing.totalBytes))")
        .accessibilityIdentifier("large-files-root")
        // `findings` equality short-circuits on shared array storage, so this identity is cheap
        // on every render, unlike re-standardizing each path.
        .task(id: findings) {
            await loadRecords()
        }
        .onChange(of: locationFilter) { _, _ in refreshListing() }
        .onChange(of: largeFileThresholdMB) { _, _ in refreshListing() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if !selectedURLs.isEmpty && !isDeleting {
                    Button {
                        requestDeleteConfirmation()
                    } label: {
                        Label("Delete Selected", systemImage: "trash")
                    }
                    .foregroundStyle(.red)
                    .accessibilityHint("Asks for confirmation, then moves the selected items to the Trash")
                }
            }

            ToolbarItem {
                Button {
                    onScan()
                } label: {
                    Label("Scan Large Files", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command])
                .help("Scan large-file locations again")
            }
        }
        .sheet(item: $cleanupRequest) { request in
            DeleteConfirmationSheet(
                selectedURLs: request.urls,
                totalBytes: request.totalBytes,
                bytesByURL: FindingFileRecordBuilder.bytesByURL(for: request.urls, records: loadedLargeFileRecords),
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
    }

    private var largeFilesContent: some View {
        List {
            if isDeleting {
                ProgressView("Moving selected files…")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            locationSection
            thresholdSection

            if listing.records.isEmpty {
                noMatchesSection
            } else {
                filesSection
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .disabled(isDeleting)
    }

    private var locationSection: some View {
        Section {
            Picker("Location", selection: $locationFilter) {
                ForEach(LargeFileLocationFilter.allCases, id: \.self) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Location")
        }
    }

    private var thresholdSection: some View {
        Section {
            Picker("Minimum size", selection: largeFileThresholdBinding) {
                ForEach(LargeFileThreshold.allCases) { threshold in
                    Text(threshold.label)
                        .tag(threshold)
                        .accessibilityIdentifier("large-file-threshold-\(threshold.megabytes)")
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("large-file-threshold-picker")
        } header: {
            Text("Minimum size")
        }
    }

    private var filesSection: some View {
        Section {
            ForEach(listing.records) { record in
                FileRowView(
                    url: record.url,
                    isSelected: selectedURLs.contains(record.url),
                    pathDisplayMode: .fullPath,
                    findingKind: record.kind,
                    metadata: record.detailMetadata,
                    canRevealInFinder: canUseProActions,
                    onToggle: { toggle(record.url) },
                    onPreview: { previewURL = record.url }
                )
            }
        } header: {
            SectionHeader(
                title: "Review-safe files over \(StorageFormatting.bytes(thresholdBytes))",
                systemImage: "doc.badge.ellipsis"
            ) {
                Text(StorageFormatting.bytes(listing.totalBytes))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var noMatchesSection: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                    .accessibilityHidden(true)
                Text("No files over \(StorageFormatting.bytes(thresholdBytes))")
                    .font(.headline)
                Text(noMatchesMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        }
    }

    private var noMatchesMessage: String {
        if !listing.hasLocationMatches {
            return "Choose another location or scan again to refresh this folder."
        }

        return "Choose a smaller minimum size to see the scanned files again."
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
        cleanupRequest = FileCleanupRequest(
            urls: selectedURLs,
            totalBytes: totalSelectedBytes
        )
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

    private func loadRecords() async {
        let findings = findings
        isLoadingRecords = true
        let records = await Task.detached(priority: .utility) {
            FindingFileRecordBuilder.records(from: findings)
        }.value
        guard !Task.isCancelled else { return }

        allLargeFileRecords = records
        selectedURLs.formIntersection(Set(records.map(\.url)))
        isLoadingRecords = false
        refreshListing()
    }

    private func refreshListing() {
        listing = LargeFileListing(
            records: loadedLargeFileRecords,
            location: locationFilter,
            thresholdBytes: thresholdBytes
        )
    }

    private var largeFileThresholdBinding: Binding<LargeFileThreshold> {
        Binding(
            get: { threshold },
            set: { largeFileThresholdMB = $0.megabytes }
        )
    }
}
