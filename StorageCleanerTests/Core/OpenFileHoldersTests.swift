import XCTest
@testable import StorageCleaner

final class OpenFileHoldersTests: XCTestCase {
    func testMatchesFilesInsideAFolderButNotItsSiblings() {
        let cache = URL(fileURLWithPath: "/work/cache")
        let sibling = URL(fileURLWithPath: "/work/cache-2")
        let file = URL(fileURLWithPath: "/work/single.db")

        let holders = OpenFileHolders.match([cache, sibling, file], openFiles: [
            (path: "/work/cache/deep/data.bin", program: "gradle"),
            (path: "/work/cache/other.bin", program: "java"),
            (path: "/work/single.db", program: "node"),
            (path: "/work", program: "Finder")
        ])

        XCTAssertEqual(holders, [cache: "gradle", file: "node"])
    }

    func testNamesTheEnclosingApp() {
        XCTAssertEqual(
            OpenFileHolders.programName(
                executablePath: "/Applications/Google Chrome.app/Contents/Frameworks/X.app/Contents/MacOS/X"
            ),
            "Google Chrome"
        )
        XCTAssertEqual(OpenFileHolders.programName(executablePath: "/usr/bin/java"), "java")
        XCTAssertEqual(OpenFileHolders.programName(executablePath: ""), "another program")
    }

    func testFindsAnotherProcessWithAnOpenFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Holders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "held.log")
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(OpenFileHolders.holders(of: [folder]), [:])

        let tail = Process()
        tail.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        tail.arguments = ["-f", file.path]
        let output = Pipe()
        tail.standardOutput = output
        try tail.run()
        defer { tail.terminate() }
        // `tail` prints the file once it has opened it.
        XCTAssertEqual(try output.fileHandleForReading.read(upToCount: 1), Data("x".utf8))

        XCTAssertEqual(OpenFileHolders.holders(of: [folder]), [folder: "tail"])
        XCTAssertEqual(OpenFileHolders.holders(of: []), [:])
    }
}
