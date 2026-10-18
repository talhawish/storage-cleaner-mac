import Foundation

protocol StorageCategoryScanning: Sendable {
    var kind: StorageFindingKind { get }
    var title: String { get }
    /// When the windowed scan should start this scanner. Only affects launch
    /// order — results and progress stay keyed to the scanner's list position.
    var launchPriority: ScanLaunchPriority { get }

    func scan() async -> CategoryScanResult
}

extension StorageCategoryScanning {
    var launchPriority: ScanLaunchPriority { .standard }
}

/// Launch ordering for `LiveStorageScanner`'s concurrency window.
enum ScanLaunchPriority: Sendable {
    /// Gates total scan time (e.g. the whole-Home walk), so it starts in the
    /// first window instead of after every scanner listed before it.
    case longRunning
    case standard
}

struct CategoryScanResult: Equatable, Sendable {
    let finding: StorageFinding?
    let inspectedItemCount: Int
    let message: String
}
