import Darwin
import Foundation

/// Finds which running program is using a folder, so cleanup can leave a cache alone while a build,
/// an emulator, or an editor still has files open in it.
///
/// Best effort, like `ProcessWorkingDirectories`: programs that can't be inspected (another user's,
/// or any from inside the App Sandbox) are simply missing. This app's own files don't count.
enum OpenFileHolders {
    /// The name of one program with an open file at or inside each of `urls`. Unused ones are absent.
    static func holders(of urls: [URL]) -> [URL: String] {
        guard !urls.isEmpty else { return [:] }
        return match(urls, openFiles: openFiles())
    }

    /// Checks each open path's ancestors against a set, so the cost doesn't grow with `urls`.
    static func match(_ urls: [URL], openFiles: [(path: String, program: String)]) -> [URL: String] {
        let urlsByPath = Dictionary(grouping: urls, by: \.normalizedFilesystemPath)
        var holders: [URL: String] = [:]
        for file in openFiles {
            var path = file.path
            while path.count > 1 {
                for url in urlsByPath[path] ?? [] where holders[url] == nil {
                    holders[url] = file.program
                }
                path = (path as NSString).deletingLastPathComponent
            }
        }
        return holders
    }

    private static func openFiles() -> [(path: String, program: String)] {
        ProcessWorkingDirectories.processIDs().filter { $0 != getpid() }.flatMap { pid in
            let paths = openFilePaths(of: pid)
            guard !paths.isEmpty else { return [(path: String, program: String)]() }
            let program = programName(of: pid)
            return paths.map { (URL(fileURLWithPath: $0).normalizedFilesystemPath, program) }
        }
    }

    private static func openFilePaths(of pid: pid_t) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard used > 0 else { return [] }

        return descriptors.prefix(Int(used) / stride).compactMap { descriptor in
            guard descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else {
                return nil
            }
            return withUnsafeBytes(of: info.pvip.vip_path) { ProcessWorkingDirectories.string(from: $0) }
        }
    }

    /// The enclosing app's name when there is one ("Google Chrome"), else the executable's.
    private static func programName(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "another program" }
        return programName(executablePath: String(bytes: buffer.prefix(Int(length)), encoding: .utf8) ?? "")
    }

    static func programName(executablePath path: String) -> String {
        let components = path.split(separator: "/")
        let app = components.first { $0.hasSuffix(".app") }.map { String($0.dropLast(".app".count)) }
        return app ?? components.last.map(String.init) ?? "another program"
    }
}
