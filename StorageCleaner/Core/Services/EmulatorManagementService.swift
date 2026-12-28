import Foundation

/// Result of an emulator inventory pass. `failureMessage` is set when a probe
/// failed outright (e.g. `simctl` errored even though the Xcode tooling is
/// installed) so the UI can distinguish "nothing installed" from "the
/// inventory is unreliable" instead of showing a misleading empty state.
struct EmulatorDiscovery: Sendable {
    let images: [EmulatorImage]
    let failureMessage: String?
}

/// Discovers and removes simulator/emulator **OS images** — the biggest space hogs in a developer's
/// toolchain (an Apple runtime is often 8+ GB; Android system images run several GB per API level).
///
/// The Emulators view also surfaces two adjacent categories developers ask about but which are not
/// OS images per se:
/// * iOS / tvOS / watchOS / visionOS **Device Support** — DWARF debug-symbol packs Xcode downloads
///   when you connect a real device. Each pack is 4–6 GB and they are re-downloaded on demand.
/// * **Simulator device instances** — individual iPhone / iPad / Apple Watch devices CoreSimulator
///   creates on top of a runtime. Orphaned instances (whose runtime is gone) are pure waste and
///   can be several GB each.
///
/// Removal is the safest mechanism per platform:
/// * Apple simulator runtimes live under SIP-protected `/System/Library/AssetsV2`, so they are removed
///   with Xcode's `simctl runtime delete` command (permanent, but re-downloadable from Apple).
/// * Simulator device instances use `simctl delete <udid>` (re-creatable from Xcode).
/// * Android system images, virtual devices, and Device Support packs are user-owned folders, so they are moved to the
///   Trash (restorable).
///
/// All side effects are injected so the logic is fully testable without touching the real system —
/// use ``live`` for production. Discovery enumerates the filesystem and runs a subprocess; call it off
/// the main thread.
struct EmulatorManagementService: Sendable {
    struct CommandOutput: Sendable {
        let exitCode: Int32
        let output: String
        var succeeded: Bool { exitCode == 0 }
    }

    /// Runs a command and returns its exit code and combined stdout/stderr.
    var runCommand: @Sendable (_ tool: URL, _ arguments: [String]) async -> CommandOutput
    /// Absolute path to Xcode's `simctl` executable, or nil when Xcode is unavailable.
    var locateSimctl: @Sendable () -> URL?
    /// Root of the Android `system-images` directory, or nil when no SDK is installed.
    var androidSystemImagesRoot: @Sendable () -> URL?
    /// Apple Device Support roots (iOS, tvOS, watchOS, visionOS). Empty array when no Xcode developer
    /// folder exists yet.
    var appleDeviceSupportRoots: @Sendable () -> [URL]
    /// Reads the `Info.plist` `Version` key from a Device Support pack. Defaults to the version
    /// embedded in the folder name when the plist is missing.
    var readDeviceSupportVersion: @Sendable (_ folder: URL) -> String?
    /// Root of the simulator device instances directory, or nil when no Xcode is installed.
    var simulatorDevicesRoot: @Sendable () -> URL?
    /// Measures an item's on-disk size.
    var measure: @Sendable (_ url: URL) -> Int64
    /// Moves an item to the Trash.
    var trashItem: @Sendable (_ url: URL) async throws -> Void
    /// Reads CoreSimulator's on-disk runtime registry — the fallback when `simctl runtime list`
    /// fails (it always does inside the App Sandbox).
    var readRuntimeRegistry: @Sendable () -> [RegisteredSimulatorRuntime] = { [] }
    /// Folder holding the Android virtual devices, or nil when there is none.
    var androidDevicesRoot: @Sendable () -> URL? = { nil }

    // MARK: - Discovery

    /// Every installed image the Emulators view can manage, sorted by platform then newest → oldest.
    /// Apple runtime sizes come from simctl (instant); everything else is returned with
    /// `bytes == 0` and sized separately via ``measuringRemainingSizes(in:)`` so the list can appear
    /// immediately.
    func discover() async -> [EmulatorImage] {
        await discoverWithDiagnostics().images
    }

    /// Like ``discover()``, but also reports when a probe failed outright — e.g. `simctl`
    /// returned a non-zero exit even though the Xcode tooling is installed. Lets the
    /// Emulators view distinguish "nothing installed" from "the inventory is unreliable".
    func discoverWithDiagnostics() async -> EmulatorDiscovery {
        // The only async work is the simctl call; the rest is filesystem walking, which is fast
        // enough to do sequentially without blocking the main thread.
        let runtimes = await discoverAppleRuntimes()
        let deviceSupport = discoverAppleDeviceSupport()
        let simulatorDevices = await discoverSimulatorDevices(trustingAvailability: runtimes.simctlListedRuntimes)
        let android = discoverAndroidImages() + (androidDevicesRoot().map { Self.androidVirtualDevices(in: $0) } ?? [])
        let images = (runtimes.images + deviceSupport + simulatorDevices.images + android)
            .sorted { lhs, rhs in
                if lhs.platform.sortIndex != rhs.platform.sortIndex {
                    return lhs.platform.sortIndex < rhs.platform.sortIndex
                }
                return lhs.key > rhs.key
            }
        return EmulatorDiscovery(
            images: images,
            failureMessage: runtimes.failureMessage ?? simulatorDevices.failureMessage
        )
    }

    /// Returns `images` with the on-disk size of every trash-managed entry filled in. Apple
    /// runtimes and CoreSimulator devices are already sized at discovery time, so they pass through
    /// unchanged.
    func measuringRemainingSizes(in images: [EmulatorImage]) -> [EmulatorImage] {
        images.map { image in
            guard let url = image.trashDirectoryURL else { return image }
            var copy = image
            copy.bytes = measure(url)
            return copy
        }
    }

    private func discoverAppleRuntimes() async -> AppleRuntimeDiscovery {
        // No simctl means no Xcode tooling: an empty result is a true empty, not a failure.
        guard let simctl = locateSimctl() else { return AppleRuntimeDiscovery(images: [], failureMessage: nil) }
        let output = await runCommand(simctl, ["runtime", "list", "-j"])
        guard output.succeeded, let data = output.output.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: RuntimeJSON].self, from: data) else {
            // simctl can't reach `simdiskimaged` from the App Sandbox. The registry on disk still
            // lists the runtimes, so they stay visible (locked) rather than vanishing.
            let registered = registryRuntimeImages()
            let failure = output.succeeded
                ? "simctl returned an unreadable simulator runtime list."
                : Self.simctlFailureMessage(listing: "simulator runtimes", output: output)
            return AppleRuntimeDiscovery(images: registered, failureMessage: registered.isEmpty ? failure : nil)
        }

        let isoFormatter = ISO8601DateFormatter()
        let relativeFormatter = RelativeDateTimeFormatter()
        let referenceDate = Date()

        let images = decoded.values.map { runtime -> EmulatorImage in
            let platformName = Self.applePlatformName(
                platformIdentifier: runtime.platformIdentifier,
                runtimeIdentifier: runtime.runtimeIdentifier
            )
            let version = runtime.version ?? "Unknown"
            let lastUsed = runtime.lastUsedAt.flatMap(isoFormatter.date(from:))
            var detail = "Build \(runtime.build ?? "—")"
            if let lastUsed {
                detail += " · last used \(relativeFormatter.localizedString(for: lastUsed, relativeTo: referenceDate))"
            }

            return EmulatorImage(
                id: runtime.identifier,
                platform: .appleSimulator,
                title: "\(platformName) \(version)",
                versionLabel: version,
                key: VersionKey.parse(version),
                bytes: runtime.sizeBytes ?? 0,
                detail: detail,
                removal: .simctlRuntime(identifier: runtime.identifier),
                isRemovable: runtime.deletable,
                lastUsed: lastUsed
            )
        }
        return AppleRuntimeDiscovery(images: images, failureMessage: nil, simctlListedRuntimes: true)
    }

    /// One-line, user-presentable description of a failed `simctl` invocation.
    private static func simctlFailureMessage(
        listing subject: String,
        output: CommandOutput
    ) -> String {
        "simctl couldn't list \(subject): \(firstMeaningfulLine(output.output))"
    }

    private func discoverAppleDeviceSupport() -> [EmulatorImage] {
        appleDeviceSupportRoots().flatMap { root -> [EmulatorImage] in
            let platformName = Self.appleDeviceSupportPlatformName(forRoot: root)
            return Self.subdirectories(of: root).compactMap { folder in
                Self.deviceSupportImage(
                    folder: folder,
                    platformName: platformName
                ) { [readDeviceSupportVersion] url in readDeviceSupportVersion(url) }
            }
        }
    }

    private func discoverSimulatorDevices(
        trustingAvailability: Bool
    ) async -> (images: [EmulatorImage], failureMessage: String?) {
        let simctlDevices = await discoverSimulatorDevicesFromSimctl(trustingAvailability: trustingAvailability)
        guard simctlDevices.didInspect else { return ([], simctlDevices.failureMessage) }

        let orphanedFolders = discoverOrphanedSimulatorDeviceFolders(
            excluding: simctlDevices.deviceDirectories
        )
        return (simctlDevices.images + orphanedFolders, nil)
    }

    private func discoverSimulatorDevicesFromSimctl(trustingAvailability: Bool) async -> SimulatorDeviceDiscovery {
        guard let simctl = locateSimctl() else {
            return SimulatorDeviceDiscovery(
                images: [], deviceDirectories: [], didInspect: false, failureMessage: nil
            )
        }
        let output = await runCommand(simctl, ["list", "devices", "-j"])
        guard output.succeeded, let data = output.output.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SimulatorDevicesJSON.self, from: data) else {
            return SimulatorDeviceDiscovery(
                images: [],
                deviceDirectories: [],
                didInspect: false,
                failureMessage: Self.simctlFailureMessage(listing: "simulator devices", output: output)
            )
        }

        let inventory = simulatorDeviceInventory(from: decoded.devices, trustingAvailability: trustingAvailability)
        return SimulatorDeviceDiscovery(
            images: inventory.images,
            deviceDirectories: inventory.directories,
            didInspect: true,
            failureMessage: nil
        )
    }

    /// `trustingAvailability` is false when simctl couldn't list runtimes: it then reports every
    /// device as "unavailable · runtime profile not found", which describes the failed probe, not
    /// the device, and would push users to delete healthy simulators.
    private func simulatorDeviceInventory(
        from devicesByRuntime: [String: [SimulatorDeviceJSON]],
        trustingAvailability: Bool
    ) -> (images: [EmulatorImage], directories: Set<String>) {
        let isoFormatter = ISO8601DateFormatter()
        let root = simulatorDevicesRoot()
        var directories = Set<String>()
        var images: [EmulatorImage] = []

        for (runtimeIdentifier, devices) in devicesByRuntime {
            for device in devices {
                let directory = Self.simulatorDeviceDirectory(for: device, root: root)
                if let directory {
                    directories.insert(directory.standardizedFileURL.path)
                }
                let version = Self.runtimeVersionLabel(from: runtimeIdentifier)
                let lastUsed = device.lastBootedAt.flatMap(isoFormatter.date(from:))
                let state = device.state.map { " · \($0)" } ?? ""
                let isUnavailable = trustingAvailability && !device.isAvailable
                let availability = isUnavailable ? " · Unavailable" : ""
                let availabilityError = isUnavailable ? device.availabilityError.map { " · \($0)" } ?? "" : ""
                images.append(
                    EmulatorImage(
                        id: device.udid,
                        platform: .simulatorDevices,
                        title: device.name,
                        versionLabel: version,
                        key: VersionKey.parse(version),
                        bytes: device.dataPathSize ?? directory.map(measure) ?? 0,
                        detail: "\(version)\(state)\(availability)\(availabilityError)",
                        removal: .simctlDevice(udid: device.udid),
                        // simctl refuses to delete a booted device. Keep it visible, but require
                        // the user to shut it down before presenting it as a cleanup candidate.
                        isRemovable: !Self.isBooted(device.state),
                        lastUsed: lastUsed,
                        isUnavailable: isUnavailable
                    )
                )
            }
        }

        return (images, directories)
    }

    private func discoverOrphanedSimulatorDeviceFolders(excluding knownDirectories: Set<String>) -> [EmulatorImage] {
        guard let root = simulatorDevicesRoot() else { return [] }
        return Self.subdirectories(of: root).compactMap { deviceDir -> EmulatorImage? in
            guard !knownDirectories.contains(deviceDir.standardizedFileURL.path) else {
                return nil
            }
            // The data path may live inside the device directory; simctl's dataPathSize is the
            // canonical size. We measure directly so orphaned devices (no simctl entry) still
            // surface with an accurate byte count.
            let folderName = deviceDir.lastPathComponent
            let metadata = Self.simulatorDeviceMetadata(at: deviceDir) ?? Self.parseSimulatorDeviceName(folderName)
            return EmulatorImage(
                id: deviceDir.path,
                platform: .simulatorDevices,
                title: metadata.title,
                versionLabel: metadata.versionLabel,
                key: VersionKey.parse(metadata.versionLabel),
                bytes: 0,
                detail: metadata.detail,
                removal: .trashDirectory(deviceDir),
                isRemovable: true,
                lastUsed: nil
            )
        }
    }

    private func discoverAndroidImages() -> [EmulatorImage] {
        guard let root = androidSystemImagesRoot() else { return [] }
        var images: [EmulatorImage] = []

        for apiDir in Self.subdirectories(of: root) {
            let apiLabel = Self.androidAPILabel(from: apiDir.lastPathComponent)
            for tagDir in Self.subdirectories(of: apiDir) {
                for abiDir in Self.subdirectories(of: tagDir) {
                    let tag = tagDir.lastPathComponent
                    let abi = abiDir.lastPathComponent
                    images.append(
                        EmulatorImage(
                            id: abiDir.path,
                            platform: .androidEmulator,
                            title: "Android \(apiLabel) · \(tag) · \(abi)",
                            versionLabel: apiLabel,
                            key: VersionKey.parse(apiLabel),
                            bytes: 0,
                            detail: "\(tag) · \(abi)",
                            removal: .trashDirectory(abiDir),
                            isRemovable: true,
                            lastUsed: nil
                        )
                    )
                }
            }
        }
        return images
    }

    // MARK: - Removal

    func remove(_ images: [EmulatorImage]) async -> EmulatorCleanupResult {
        var removedIDs: [String] = []
        var reclaimed: Int64 = 0
        var failures: [EmulatorCleanupResult.Failure] = []

        let simctl = locateSimctl()
        // Remove device records before runtimes. A selected runtime can be shared by many
        // devices, and deleting it first can make the subsequent device cleanup fail or leave
        // stale device records associated with a runtime that no longer exists.
        let orderedImages = images.sorted {
            Self.removalPriority(for: $0.removal) < Self.removalPriority(for: $1.removal)
        }
        for image in orderedImages where image.isRemovable {
            let result = await removeSingle(image, using: simctl)
            if let failure = result.failure {
                failures.append(failure)
            } else if let removedID = result.removedID {
                removedIDs.append(removedID)
                reclaimed += result.reclaimedBytes
            }
        }

        return EmulatorCleanupResult(
            removedIDs: removedIDs,
            totalBytesReclaimed: reclaimed,
            failures: failures
        )
    }

    private struct SingleRemovalResult {
        let removedID: String?
        let reclaimedBytes: Int64
        let failure: EmulatorCleanupResult.Failure?
    }

    private func removeSingle(_ image: EmulatorImage, using simctl: URL?) async -> SingleRemovalResult {
        switch image.removal {
        case let .simctlRuntime(identifier):
            return await removeWithSimctl(
                image,
                simctl: simctl,
                arguments: ["runtime", "delete", identifier]
            )
        case let .simctlDevice(udid):
            return await removeWithSimctl(
                image,
                simctl: simctl,
                arguments: ["delete", udid]
            )
        case let .trashDirectory(url):
            return await trash([url], for: image)
        case let .androidVirtualDevice(folder, descriptor):
            return await trash([folder, descriptor].compactMap { $0 }, for: image)
        }
    }

    /// Moves `urls` to the Trash in order; the first is the folder `image` is measured by.
    private func trash(_ urls: [URL], for image: EmulatorImage) async -> SingleRemovalResult {
        let size = image.bytes > 0 ? image.bytes : urls.first.map(measure) ?? 0
        do {
            for url in urls { try await trashItem(url) }
            return SingleRemovalResult(removedID: image.id, reclaimedBytes: size, failure: nil)
        } catch {
            return SingleRemovalResult(
                removedID: nil,
                reclaimedBytes: 0,
                failure: .init(id: image.id, message: error.localizedDescription)
            )
        }
    }

    private func removeWithSimctl(
        _ image: EmulatorImage,
        simctl: URL?,
        arguments: [String]
    ) async -> SingleRemovalResult {
        guard let simctl else {
            return SingleRemovalResult(
                removedID: nil,
                reclaimedBytes: 0,
                failure: .init(id: image.id, message: "Xcode's simctl command was not found.")
            )
        }
        let output = await runCommand(simctl, arguments)
        if output.succeeded {
            return SingleRemovalResult(removedID: image.id, reclaimedBytes: image.bytes, failure: nil)
        }
        return SingleRemovalResult(
            removedID: nil,
            reclaimedBytes: 0,
            failure: .init(id: image.id, message: Self.firstMeaningfulLine(output.output))
        )
    }

    private static func removalPriority(for removal: EmulatorRemoval) -> Int {
        switch removal {
        case .simctlDevice: 0
        case .simctlRuntime: 1
        case .trashDirectory, .androidVirtualDevice: 2
        }
    }

    private static func isBooted(_ state: String?) -> Bool {
        guard let state else { return false }
        return state.caseInsensitiveCompare("Booted") == .orderedSame
    }
}

// MARK: - Live implementation

extension EmulatorManagementService {
    static let live = EmulatorManagementService(
        runCommand: { tool, arguments in
            do {
                let result = try await SystemProcessExecutor().run(
                    executable: tool,
                    arguments: arguments
                )
                return CommandOutput(exitCode: result.exitCode, output: result.combinedOutput)
            } catch {
                return CommandOutput(exitCode: -1, output: error.localizedDescription)
            }
        },
        locateSimctl: {
            let fileManager = FileManager.default
            var developerDirectories: [URL] = []
            if let developerDirectory = ProcessInfo.processInfo.environment["DEVELOPER_DIR"],
               developerDirectory.hasPrefix("/") {
                developerDirectories.append(URL(fileURLWithPath: developerDirectory, isDirectory: true))
            }

            let selectedDeveloperDirectory = URL(fileURLWithPath: "/var/db/xcode_select_link")
                .resolvingSymlinksInPath()
            if selectedDeveloperDirectory.path != "/var/db/xcode_select_link" {
                developerDirectories.append(selectedDeveloperDirectory)
            }
            developerDirectories.append(URL(
                fileURLWithPath: "/Applications/Xcode.app/Contents/Developer",
                isDirectory: true
            ))

            if let applications = try? fileManager.contentsOfDirectory(
                at: URL(fileURLWithPath: "/Applications", isDirectory: true),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                developerDirectories.append(contentsOf: applications
                    .filter { $0.lastPathComponent.hasPrefix("Xcode") && $0.pathExtension == "app" }
                    .map { $0.appending(path: "Contents/Developer", directoryHint: .isDirectory) })
            }

            var seen = Set<String>()
            for developerDirectory in developerDirectories where seen.insert(developerDirectory.path).inserted {
                let simctl = developerDirectory.appending(path: "usr/bin/simctl")
                if fileManager.isExecutableFile(atPath: simctl.path) { return simctl }
            }
            return nil
        },
        androidSystemImagesRoot: {
            let fileManager = FileManager.default
            let environment = ProcessInfo.processInfo.environment
            var roots: [URL] = []
            for key in ["ANDROID_SDK_ROOT", "ANDROID_HOME"] where environment[key] != nil {
                if let path = environment[key] { roots.append(URL(fileURLWithPath: path)) }
            }
            roots.append(UserHomeDirectory.url.appendingPathComponent("Library/Android/sdk"))
            for root in roots {
                let images = root.appendingPathComponent("system-images")
                if fileManager.fileExists(atPath: images.path) { return images }
            }
            return nil
        },
        appleDeviceSupportRoots: {
            DependencyPaths.Apple.deviceSupportRoots.filter { url in
                FileManager.default.fileExists(atPath: url.path)
            }
        },
        readDeviceSupportVersion: { folder in
            let plistURL = folder.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let raw = try? PropertyListSerialization.propertyList(from: data, format: nil),
                  let dict = raw as? [String: Any],
                  let version = dict["Version"] as? String else {
                return nil
            }
            return version
        },
        simulatorDevicesRoot: {
            let url = DependencyPaths.Apple.coreSimulator.appendingPathComponent("Devices")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        },
        measure: { StorageFormatting.itemSize(at: $0) },
        trashItem: { try await WorkspaceTrashMover().moveOneToTrash($0) },
        readRuntimeRegistry: { SimulatorRuntimeRegistry.read(from: SimulatorRuntimeRegistry.liveURL) },
        androidDevicesRoot: {
            let url = AndroidStudioCacheDiscovery.avdRoot
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    )
}

// MARK: - simctl JSON

/// One entry from `simctl runtime list -j` (keyed by UUID at the top level). All fields except
/// `identifier` are optional in the output; `deletable` defaults to `false` so a missing flag never
/// makes a bundled runtime appear removable.
private struct RuntimeJSON: Decodable {
    let identifier: String
    let version: String?
    let build: String?
    let deletable: Bool
    let sizeBytes: Int64?
    let platformIdentifier: String?
    let runtimeIdentifier: String?
    let lastUsedAt: String?

    private enum CodingKeys: String, CodingKey {
        case identifier, version, build, deletable, sizeBytes
        case platformIdentifier, runtimeIdentifier, lastUsedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try container.decode(String.self, forKey: .identifier)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        build = try container.decodeIfPresent(String.self, forKey: .build)
        deletable = try container.decodeIfPresent(Bool.self, forKey: .deletable) ?? false
        sizeBytes = try container.decodeIfPresent(Int64.self, forKey: .sizeBytes)
        platformIdentifier = try container.decodeIfPresent(String.self, forKey: .platformIdentifier)
        runtimeIdentifier = try container.decodeIfPresent(String.self, forKey: .runtimeIdentifier)
        lastUsedAt = try container.decodeIfPresent(String.self, forKey: .lastUsedAt)
    }
}

private struct AppleRuntimeDiscovery {
    let images: [EmulatorImage]
    let failureMessage: String?
    /// `true` only when simctl itself listed the runtimes, so its device availability is reliable.
    var simctlListedRuntimes = false
}

private struct SimulatorDeviceDiscovery: Sendable {
    let images: [EmulatorImage]
    let deviceDirectories: Set<String>
    let didInspect: Bool
    /// Set when simctl ran but failed; `nil` when Xcode is simply absent.
    let failureMessage: String?
}

private struct SimulatorDevicesJSON: Decodable {
    let devices: [String: [SimulatorDeviceJSON]]
}

struct SimulatorDeviceJSON: Decodable, Sendable {
    let name: String
    let udid: String
    let state: String?
    let isAvailable: Bool
    let availabilityError: String?
    let dataPath: String?
    let dataPathSize: Int64?
    let lastBootedAt: String?

    private enum CodingKeys: String, CodingKey {
        case name, udid, state, isAvailable, availabilityError
        case dataPath, dataPathSize, lastBootedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        udid = try container.decode(String.self, forKey: .udid)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        isAvailable = try container.decodeIfPresent(Bool.self, forKey: .isAvailable) ?? true
        availabilityError = try container.decodeIfPresent(String.self, forKey: .availabilityError)
        dataPath = try container.decodeIfPresent(String.self, forKey: .dataPath)
        dataPathSize = try container.decodeIfPresent(Int64.self, forKey: .dataPathSize)
        lastBootedAt = try container.decodeIfPresent(String.self, forKey: .lastBootedAt)
    }
}
