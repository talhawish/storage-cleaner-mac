import Foundation

/// One Apple simulator runtime recorded in CoreSimulator's disk-image registry
/// (`/Library/Developer/CoreSimulator/Images/images.plist`).
struct RegisteredSimulatorRuntime: Equatable, Sendable {
    let uuid: String
    let runtimeIdentifier: String
    let platformIdentifier: String?
    let build: String?
    let lastUsed: Date?
    /// The runtime's disk-image payload, used to measure its size.
    let payloadURL: URL?
}

/// Reads CoreSimulator's runtime registry directly from disk.
///
/// The Mac App Store build runs in the App Sandbox, where `simctl runtime list` cannot reach the
/// `simdiskimaged` service and fails outright. The registry plist is world-readable, so it is the
/// fallback that keeps multi-GB runtimes visible instead of silently disappearing from the list.
enum SimulatorRuntimeRegistry {
    static let liveURL = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Images/images.plist")

    static func read(from url: URL) -> [RegisteredSimulatorRuntime] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parse(data)
    }

    static func parse(_ data: Data) -> [RegisteredSimulatorRuntime] {
        guard let raw = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let root = raw as? [String: Any],
              let images = root["images"] as? [[String: Any]] else {
            return []
        }
        return images.compactMap(runtime(from:))
    }

    private static func runtime(from entry: [String: Any]) -> RegisteredSimulatorRuntime? {
        guard let uuid = entry["uuid"] as? String,
              let info = entry["runtimeInfo"] as? [String: Any],
              let identifier = info["bundleIdentifier"] as? String else {
            return nil
        }
        return RegisteredSimulatorRuntime(
            uuid: uuid,
            runtimeIdentifier: identifier,
            platformIdentifier: info["platformIdentifier"] as? String,
            build: info["build"] as? String,
            lastUsed: entry["lastUsedAt"] as? Date,
            payloadURL: fileURL(from: entry["path"])
        )
    }

    /// Registry paths are stored as `{ "relative": "file:///…" }` dictionaries.
    private static func fileURL(from value: Any?) -> URL? {
        guard let dictionary = value as? [String: Any],
              let relative = dictionary["relative"] as? String,
              let url = URL(string: relative), url.isFileURL else {
            return nil
        }
        return url
    }
}

extension EmulatorManagementService {
    /// Shown on runtimes the app can list but not remove because the sandbox blocks `simdiskimaged`.
    static let sandboxedRuntimeRemovalHint = "Remove in Xcode › Settings › Components"

    /// Runtimes from the on-disk registry, presented as locked rows: deleting a runtime needs the
    /// `simdiskimaged` service that the sandbox blocks, so the row points to Xcode instead of
    /// offering a removal that would fail.
    func registryRuntimeImages() -> [EmulatorImage] {
        let relativeFormatter = RelativeDateTimeFormatter()
        let referenceDate = Date()
        return readRuntimeRegistry().map { runtime in
            let platformName = Self.applePlatformName(
                platformIdentifier: runtime.platformIdentifier,
                runtimeIdentifier: runtime.runtimeIdentifier
            )
            let versionLabel = Self.runtimeVersionLabel(from: runtime.runtimeIdentifier)
            let version = versionLabel.split(separator: " ").last.map(String.init) ?? versionLabel
            var detail = "Build \(runtime.build ?? "—")"
            if let lastUsed = runtime.lastUsed {
                detail += " · last used \(relativeFormatter.localizedString(for: lastUsed, relativeTo: referenceDate))"
            }
            return EmulatorImage(
                id: runtime.uuid,
                platform: .appleSimulator,
                title: "\(platformName) \(version)",
                versionLabel: version,
                key: VersionKey.parse(version),
                bytes: runtime.payloadURL.map(measure) ?? 0,
                detail: detail,
                removal: .simctlRuntime(identifier: runtime.uuid),
                isRemovable: false,
                lastUsed: runtime.lastUsed,
                lockedReason: Self.sandboxedRuntimeRemovalHint
            )
        }
    }
}
