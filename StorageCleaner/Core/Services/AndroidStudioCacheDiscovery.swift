import Darwin
import Foundation

/// Finds Android Studio's regenerable storage whose folder names change over time: the versioned
/// IDE cache folders (`AndroidStudio2024.3`, …) and each emulator's quick-boot snapshots.
///
/// Snapshots only speed up the next emulator launch — without them it cold-boots and saves a new
/// one — but an emulator that is running holds them open, so its AVD is skipped while the
/// emulator's lock files exist.
enum AndroidStudioCacheDiscovery {
    static var googleCachesRoot: URL { DependencyPaths.home("Library/Caches/Google") }
    static var avdRoot: URL { DependencyPaths.home(".android/avd") }

    private static let snapshotsFolderName = "snapshots"
    private static let avdExtension = "avd"
    /// Written by the emulator while it runs and removed when it exits.
    private static let runningLockFileName = "hardware-qemu.ini.lock"
    /// Locked by a running emulator, but left on disk after it exits.
    private static let sharedLockFileName = "multiinstance.lock"

    /// Every existing Android Studio cache folder and stopped emulator's snapshots folder.
    static func discover(
        googleCachesRoot: URL = googleCachesRoot,
        avdRoot: URL = avdRoot,
        fileManager: FileManager = .default
    ) -> [URL] {
        studioCacheFolders(in: googleCachesRoot, fileManager: fileManager)
            + emulatorSnapshotFolders(in: avdRoot, fileManager: fileManager)
    }

    static func studioCacheFolders(in root: URL, fileManager: FileManager = .default) -> [URL] {
        subdirectories(of: root, fileManager: fileManager)
            .filter { $0.lastPathComponent.hasPrefix("AndroidStudio") }
    }

    static func emulatorSnapshotFolders(in avdRoot: URL, fileManager: FileManager = .default) -> [URL] {
        subdirectories(of: avdRoot, fileManager: fileManager)
            .filter { $0.pathExtension == avdExtension && !isRunning($0, fileManager: fileManager) }
            .map { $0.appending(path: snapshotsFolderName, directoryHint: .isDirectory) }
            .filter { fileManager.fileExists(atPath: $0.path) }
    }

    /// `true` for `~/.android/avd/<name>.avd/snapshots`. Lets `RegenerableContentPolicy` delete
    /// snapshots outright, since the emulator recreates them.
    static func isEmulatorSnapshotFolder(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        guard standardized.lastPathComponent == snapshotsFolderName else { return false }
        let avd = standardized.deletingLastPathComponent()
        return avd.pathExtension == avdExtension
            && avd.deletingLastPathComponent().matchesFilesystemURL(avdRoot)
    }

    /// `true` while an emulator has the device open.
    static func isRunning(_ avd: URL, fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: avd.appending(path: runningLockFileName).path)
            || isLockHeld(avd.appending(path: sharedLockFileName))
    }

    /// Whether another process holds a lock on `file`. A lock file that can't be opened counts as
    /// held; one that doesn't exist does not.
    private static func isLockHeld(_ file: URL) -> Bool {
        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return errno != ENOENT }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_SH | LOCK_NB) == 0 else { return true }
        flock(descriptor, LOCK_UN)
        var request = Darwin.flock()
        request.l_type = Int16(F_WRLCK)
        request.l_whence = Int16(SEEK_SET)
        guard fcntl(descriptor, F_GETLK, &request) == 0 else { return true }
        return request.l_type != Int16(F_UNLCK)
    }

    private static func subdirectories(of root: URL, fileManager: FileManager) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
