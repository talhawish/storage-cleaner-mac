import Foundation

struct DetailDirectoryLevel: Identifiable, Equatable, Sendable {
    let root: URL
    let title: String
    let urls: [URL]

    var id: URL { root }
}

enum DetailDirectoryChildren {
    private static let entryKeys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey]

    /// Categories whose reclaimable bytes often sit in dotfiles, so drilling in must show them.
    static func includesHiddenFiles(for kind: StorageFindingKind) -> Bool {
        [.largeFolders, .localAIModels, .aiModelCaches].contains(kind)
    }

    static func level(for url: URL, includingHiddenFiles: Bool = false) -> DetailDirectoryLevel? {
        let childRoot = childrenRoot(for: url)
        let children = childURLs(in: childRoot, includingHiddenFiles: includingHiddenFiles)
        guard !children.isEmpty else { return nil }
        return DetailDirectoryLevel(root: url, title: url.lastPathComponent, urls: children)
    }

    /// Whether `level(for:)` would return a level, without listing or sorting every child: the
    /// shallow enumeration stops at the first file or folder. Cheap enough to probe every row.
    static func hasChildren(for url: URL, includingHiddenFiles: Bool = false) -> Bool {
        let options: FileManager.DirectoryEnumerationOptions = includingHiddenFiles
            ? [.skipsSubdirectoryDescendants]
            : [.skipsSubdirectoryDescendants, .skipsHiddenFiles]
        guard let entries = FileManager.default.enumerator(
            at: childrenRoot(for: url),
            includingPropertiesForKeys: Array(entryKeys),
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            return false
        }

        for case let entry as URL in entries where isListable(entry) {
            return true
        }
        return false
    }

    private static func childrenRoot(for url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if path == DependencyPaths.Apple.coreSimulator.standardizedFileURL.path {
            return url.appendingPathComponent("Devices", isDirectory: true)
        }
        return url
    }

    private static func childURLs(in url: URL, includingHiddenFiles: Bool) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = includingHiddenFiles ? [] : [.skipsHiddenFiles]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(entryKeys),
            options: options
        ) else {
            return []
        }

        return entries
            .filter(isListable)
            .sorted { lhs, rhs in
                lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
            }
    }

    private static func isListable(_ entry: URL) -> Bool {
        let values = try? entry.resourceValues(forKeys: entryKeys)
        return values?.isDirectory == true || values?.isRegularFile == true
    }
}
