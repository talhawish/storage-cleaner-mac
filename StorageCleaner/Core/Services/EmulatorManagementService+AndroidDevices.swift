import Foundation

/// Android virtual devices: the emulators created in Android Studio's Device Manager. Each is a
/// `<name>.avd` folder with the device's disks, plus a `<name>.ini` that points to it. Both go
/// together, or the Device Manager keeps listing a broken device.
extension EmulatorManagementService {
    var skippingTrash: any EmulatorsServicing {
        var service = self
        service.trashItem = { _ = try PermanentItemRemover.remove($0) }
        return service
    }

    static func androidVirtualDevices(
        in root: URL,
        fileManager: FileManager = .default
    ) -> [EmulatorImage] {
        subdirectories(of: root)
            .filter { $0.pathExtension == "avd" }
            .map { folder in
                let name = folder.deletingPathExtension().lastPathComponent
                let descriptor = root.appending(path: "\(name).ini")
                let hasDescriptor = fileManager.fileExists(atPath: descriptor.path)
                let settings = iniValues(at: folder.appending(path: "config.ini"))
                let target = settings["target"] ?? iniValues(at: descriptor)["target"]
                let apiLabel = target.map(androidAPILabel(from:)) ?? "Unknown API"
                let isRunning = AndroidStudioCacheDiscovery.isRunning(folder, fileManager: fileManager)
                return EmulatorImage(
                    id: folder.path,
                    platform: .androidVirtualDevice,
                    title: settings["avd.ini.displayname"] ?? name.replacingOccurrences(of: "_", with: " "),
                    versionLabel: apiLabel,
                    key: VersionKey.parse(apiLabel),
                    bytes: 0,
                    detail: "Android \(apiLabel) · \(folder.lastPathComponent)",
                    removal: .androidVirtualDevice(folder: folder, descriptor: hasDescriptor ? descriptor : nil),
                    isRemovable: !isRunning,
                    lastUsed: nil,
                    lockedReason: isRunning ? "Running · quit the emulator to remove it" : nil
                )
            }
    }

    /// `key=value` lines of an Android `.ini` file.
    private static func iniValues(at url: URL) -> [String: String] {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return contents.split(whereSeparator: \.isNewline).reduce(into: [:]) { values, line in
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { return }
            values[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
        }
    }
}
