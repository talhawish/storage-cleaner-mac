import XCTest
@testable import StorageCleaner

/// Screens are rebuilt on every visit, so their models must keep results and running work.
@MainActor
final class ScreenModelsTests: XCTestCase {
    func testReturningToApplicationsKeepsResultsWhileRefreshing() async {
        let gate = Gate()
        let model = AppsViewModel(discover: { await gate.next() })

        model.refresh()
        XCTAssertEqual(model.state, .loading)
        await gate.release([Self.app("First")])
        await wait { model.state == .loaded }

        model.refresh()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.apps.map(\.name), ["First"])
        await gate.release([Self.app("Second")])
        await wait { model.apps.map(\.name) == ["Second"] }
    }

    func testReturningDuringALoadDoesNotStartAnother() async {
        let gate = Gate()
        let model = AppsViewModel(discover: { await gate.next() })
        model.refresh()
        await wait { await gate.requestCount == 1 }
        model.refresh()
        await gate.release([])
        await wait { model.state == .loaded }
        let requests = await gate.requestCount
        XCTAssertEqual(requests, 1)
    }

    func testCancellingIsNotReportedAsHavingNoApps() async {
        let gate = Gate()
        let model = AppsViewModel(discover: { await gate.next() })
        model.refresh()
        await wait { await gate.requestCount == 1 }
        model.stop()
        await gate.release([Self.app("Late")])
        XCTAssertEqual(model.state, .stopped)
        XCTAssertTrue(model.apps.isEmpty)
    }

    func testCommandLineToolsKeepSizesAcrossVisits() async {
        let programs = [CLIProgramCatalog.descriptor(for: URL(fileURLWithPath: "/usr/local/bin/sample"))]
        let model = CLIProgramsViewModel(discover: { programs }, measure: { _ in 42 })
        model.refresh()
        await wait { model.totalBytes == 42 }

        model.refresh()
        XCTAssertEqual(model.totalBytes, 42)
        XCTAssertEqual(model.programs.count, 1)
    }

    func testCancellingIsNotReportedAsHavingNoCommandLineTools() {
        let model = CLIProgramsViewModel(discover: { [] })
        model.refresh()
        model.stop()
        XCTAssertTrue(model.wasStopped)
        XCTAssertFalse(model.isLoading)
    }

    private func wait(
        file: StaticString = #filePath,
        line: UInt = #line,
        for condition: () async -> Bool
    ) async {
        for _ in 0..<400 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out", file: file, line: line)
    }

    private static func app(_ name: String) -> AppItem {
        AppItem(
            name: name,
            bundleIdentifier: "com.example.\(name)",
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            sizeBytes: 1,
            isSystemApp: false
        )
    }
}

private actor Gate {
    private(set) var requestCount = 0
    private var waiting: [CheckedContinuation<[AppItem], Never>] = []
    private var ready: [[AppItem]] = []

    func next() async -> [AppItem] {
        requestCount += 1
        if !ready.isEmpty { return ready.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }

    func release(_ apps: [AppItem]) {
        if waiting.isEmpty { ready.append(apps) } else { waiting.removeFirst().resume(returning: apps) }
    }
}
