import SwiftUI

/// The dashboard's per-section scanning view. Thin wrapper around the
/// reusable `ScanningLoaderView` that pulls live state from
/// `DashboardViewModel`. Per-section filtering (e.g. only show the
/// Duplicates page's screenshot/video/document scanners) happens at the
/// call site in `AppShellView`.
struct ScanProgressView: View {
    @Bindable var viewModel: DashboardViewModel
    let title: String
    let subtitle: String
    let visibleScannerKinds: Set<StorageFindingKind>?

    /// How long the scan may go without news before the view explains what it could be waiting for.
    private static let quietPeriod: Duration = .seconds(10)
    @State private var isQuiet = false

    init(
        viewModel: DashboardViewModel,
        title: String = "Scanning storage categories",
        subtitle: String = "This can take a moment on large folders.",
        visibleScannerKinds: Set<StorageFindingKind>? = nil
    ) {
        self.viewModel = viewModel
        self.title = title
        self.subtitle = subtitle
        self.visibleScannerKinds = visibleScannerKinds
    }

    var body: some View {
        ScanningLoaderView(
            title: displayTitle,
            subtitle: displaySubtitle,
            notice: isQuiet ? Self.quietNotice : nil,
            progress: viewModel.progress == 0 ? nil : viewModel.progress,
            currentLocation: viewModel.currentLocation,
            scannedItemCount: viewModel.scannedItemCount,
            scanners: filteredScanners,
            cancelAction: viewModel.cancelScan
        )
        .task(id: "\(viewModel.progress)-\(viewModel.scannedItemCount)") {
            isQuiet = false
            try? await Task.sleep(for: Self.quietPeriod)
            guard !Task.isCancelled else { return }
            isQuiet = true
        }
        .navigationTitle(title)
        .navigationSubtitle("\(StorageFormatting.items(viewModel.scannedItemCount)) inspected")
    }

    /// macOS pauses the app's file access until the user answers a folder prompt, and doesn't tell
    /// the app, so this names the likely cause without claiming it.
    private static let quietNotice = "This step is taking a while. If macOS is asking whether Storage Cleaner "
        + "may access a folder or data from other apps, answer it so the scan can continue."

    private var isWaitingForAnotherScan: Bool {
        visibleScannerKinds.map { viewModel.isQueued(Array($0)) } ?? false
    }

    private var displayTitle: String {
        isWaitingForAnotherScan ? "Up next" : title
    }

    private var displaySubtitle: String {
        if isWaitingForAnotherScan {
            return "This scan starts as soon as the running one is done."
        }
        if visibleScannerKinds != nil, viewModel.isFullScanRunning {
            return "Part of the full scan. You can use other screens while it runs."
        }
        return subtitle
    }

    private var filteredScanners: [ScannerLoaderItem] {
        let progress = viewModel.scannerProgress.map(ScannerLoaderItem.init(progress:))
        guard let visibleScannerKinds else { return progress }
        return progress.filter { item in
            guard let kind = StorageFindingKind(rawValue: item.id) else { return false }
            return visibleScannerKinds.contains(kind)
        }
    }
}
