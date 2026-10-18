import Darwin
import Foundation

/// Removes an item permanently, recovering from read-only directories.
///
/// Some tools deliberately write their caches read-only — Go's module cache marks every module
/// directory `0555` — so a plain `removeItem` fails with a permission error halfway through and
/// leaves a half-deleted tree. On that failure the remover grants the owner write permission to
/// the directories *inside the item being deleted* (never following symlinks) and retries once.
enum PermanentItemRemover {
    enum Outcome: Equatable, Sendable {
        case removed
        case alreadyMissing
    }

    static func remove(_ url: URL, fileManager: FileManager = .default) throws -> Outcome {
        guard try FileItemExistence.attributes(at: url, fileManager: fileManager) != nil else {
            return .alreadyMissing
        }
        do {
            try fileManager.removeItem(at: url)
        } catch {
            if FileItemExistence.isMissingItemError(error) { return .alreadyMissing }
            guard isPermissionError(error), makeDirectoriesWritable(in: url, fileManager: fileManager) else {
                throw error
            }
            do {
                try fileManager.removeItem(at: url)
            } catch {
                guard FileItemExistence.isMissingItemError(error) else { throw error }
            }
        }
        return .removed
    }

    /// Returns `true` when at least one directory needed its permissions widened.
    private static func makeDirectoriesWritable(in root: URL, fileManager: FileManager) -> Bool {
        var changed = addOwnerWrite(toDirectoryAt: root.path)
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return changed
        }
        for case let url as URL in enumerator {
            guard !Task.isCancelled else { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            changed = addOwnerWrite(toDirectoryAt: url.path) || changed
        }
        return changed
    }

    private static func addOwnerWrite(toDirectoryAt path: String) -> Bool {
        var status = stat()
        guard lstat(path, &status) == 0,
              (status.st_mode & S_IFMT) == S_IFDIR,
              status.st_uid == getuid(),
              (status.st_mode & S_IWUSR) == 0 else {
            return false
        }
        return chmod(path, (status.st_mode & ~S_IFMT) | S_IWUSR | S_IXUSR) == 0
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == CocoaError.Code.fileWriteNoPermission.rawValue {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isPermissionError(underlying)
        }
        return nsError.domain == NSPOSIXErrorDomain && (nsError.code == EACCES || nsError.code == EPERM)
    }
}
