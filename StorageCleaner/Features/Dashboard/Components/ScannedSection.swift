import SwiftUI

/// The states every scan-backed screen shares: scanning, access needed, failed, not scanned yet,
/// nothing found, and results. A screen supplies only its own copy and its results view.
struct ScannedSection<Initial: View, Empty: View, Results: View>: View {
    let viewModel: DashboardViewModel
    let kinds: [StorageFindingKind]
    let scanTitle: String
    let scanSubtitle: String
    let hasFindings: Bool
    /// Keeps the "not scanned yet" state until every kind was covered, for a screen whose kinds
    /// overlap other screens and would otherwise present their results as its own.
    var needsEveryKindScanned = false
    @ViewBuilder let initial: Initial
    @ViewBuilder let empty: Empty
    @ViewBuilder let results: Results

    private static var inset: CGFloat { 28 }

    var body: some View {
        switch viewModel.phase(for: kinds) {
        case .scanning:
            ViewThatFits(in: .vertical) {
                scanProgress
                ScrollView { scanProgress }
            }
        case .permissionRequired:
            PermissionRequiredView(
                blockedPermissions: viewModel.blockedPermissions,
                onOpenSettings: viewModel.openSystemSettings,
                onGrantAccess: viewModel.grantHomeFolderAccess
            )
            .padding(Self.inset)
        case let .failed(message):
            ErrorStateView(message: message, retry: { viewModel.startScan(for: kinds) })
                .padding(Self.inset)
        case .idle:
            initial.padding(Self.inset)
        case .empty, .results:
            settled
        }
    }

    private var scanProgress: some View {
        ScanProgressView(
            viewModel: viewModel,
            title: scanTitle,
            subtitle: scanSubtitle,
            visibleScannerKinds: Set(kinds)
        )
        .padding(Self.inset)
    }

    @ViewBuilder private var settled: some View {
        let isCovered = viewModel.hasScanned(kinds)
        if hasFindings, isCovered || !needsEveryKindScanned {
            results
        } else if isCovered {
            empty.padding(Self.inset)
        } else {
            initial.padding(Self.inset)
        }
    }
}
