import Darwin
import Foundation

/// Working directories of the user's running processes: a dev server, a terminal, or a coding
/// agent sitting in a project means the project is in use even when no file has changed lately.
///
/// Best effort. Processes that can't be inspected (another user's, or any from inside the App
/// Sandbox) are simply missing.
enum ProcessWorkingDirectories {
    static func current() -> [URL] {
        Set(processIDs().compactMap(workingDirectory(of:))).sorted()
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func processIDs() -> [pid_t] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return count > 0 ? Array(pids.prefix(Int(count))) : []
    }

    private static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { string(from: $0) }
    }

    /// A path from a fixed-size, zero-terminated C buffer; `nil` when it is empty.
    static func string(from bytes: UnsafeRawBufferPointer) -> String? {
        let path = String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
        return path?.isEmpty == false ? path : nil
    }
}
