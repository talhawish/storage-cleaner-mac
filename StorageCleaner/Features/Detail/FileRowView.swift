import SwiftUI

struct FileRowView: View {
    enum PathDisplayMode {
        case parentName
        case fullPath
    }

    let url: URL
    let isSelected: Bool
    let pathDisplayMode: PathDisplayMode
    let findingKind: StorageFindingKind?
    let metadata: DetailFileMetadata?
    let precomputedBytes: Int64?
    let canOpen: Bool
    let canRevealInFinder: Bool
    /// When `false`, the parent owns metadata loading and the row only displays what it is given.
    let loadsMissingMetadata: Bool
    let onToggle: () -> Void
    let onPreview: (() -> Void)?
    let onOpen: (() -> Void)?

    @State private var loadedMetadata: DetailFileMetadata?
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    init(
        url: URL,
        isSelected: Bool,
        pathDisplayMode: PathDisplayMode = .parentName,
        findingKind: StorageFindingKind? = nil,
        metadata: DetailFileMetadata? = nil,
        precomputedBytes: Int64? = nil,
        canOpen: Bool = false,
        canRevealInFinder: Bool = true,
        loadsMissingMetadata: Bool = true,
        onToggle: @escaping () -> Void,
        onPreview: (() -> Void)? = nil,
        onOpen: (() -> Void)? = nil
    ) {
        self.url = url
        self.isSelected = isSelected
        self.pathDisplayMode = pathDisplayMode
        self.findingKind = findingKind
        self.metadata = metadata
        self.precomputedBytes = precomputedBytes
        self.canOpen = canOpen
        self.canRevealInFinder = canRevealInFinder
        self.loadsMissingMetadata = loadsMissingMetadata
        self.onToggle = onToggle
        self.onPreview = onPreview
        self.onOpen = onOpen
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { isSelected },
                set: { _ in onToggle() }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .accessibilityLabel("Select \(url.lastPathComponent)")

            previewControl

            VStack(alignment: .leading, spacing: 3) {
                Text(displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(currentMetadata.exists ? .primary : .secondary)

                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(parentDirectoryName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(pathDisplayMode == .fullPath ? 2 : 1)
                        .truncationMode(.middle)
                        .help(pathDescription)
                }
            }

            Spacer()

            if canOpen, let onOpen {
                Button(action: onOpen) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(displayName)")
                .accessibilityLabel("Open \(displayName)")
            }

            VStack(alignment: .trailing, spacing: 3) {
                sizeLabel

                if let date = currentMetadata.modifiedAt {
                    Text(date.formatted(.relative(presentation: .named)))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .onHover { isHovering = $0 }
        .focusable(onPreview != nil)
        .focused($isFocused)
        .onKeyPress(.space) { previewFromKeyboard() }
        .onKeyPress(.return) { previewFromKeyboard() }
        .contextMenu {
            if let onPreview {
                Button("Preview", systemImage: "eye") {
                    onPreview()
                }
                Divider()
            }
            Button(isSelected ? "Deselect" : "Select", systemImage: "checkmark.circle") { onToggle() }
            Button("Show in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .disabled(!canRevealInFinder)
        }
        .task(id: url) { await loadMetadataIfNeeded() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    @ViewBuilder private var sizeLabel: some View {
        if !currentMetadata.exists {
            Label("Missing", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
        } else if let bytes = loadedBytes {
            Text(StorageFormatting.bytes(bytes))
                .font(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
        } else {
            Text("Calculating…")
                .font(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private var currentMetadata: DetailFileMetadata {
        metadata ?? loadedMetadata ?? DetailFileMetadata(
            exists: true,
            bytes: 0,
            modifiedAt: nil,
            displayName: nil,
            parentDisplayName: nil
        )
    }

    /// The size to show: loaded metadata when available, otherwise the scan-time size, so a
    /// row never waits on a re-measurement the scan already did.
    private var loadedBytes: Int64? {
        (metadata ?? loadedMetadata)?.bytes ?? precomputedBytes
    }

    private var displayName: String {
        currentMetadata.displayName ?? url.lastPathComponent
    }

    private var previewControl: some View {
        FileRowPreviewControl(
            url: url,
            findingKind: findingKind,
            isFocused: isFocused,
            isHovering: isHovering,
            onPreview: previewAction
        )
    }

    private var rowBackground: Color {
        if isFocused {
            return Color.accentColor.opacity(0.08)
        }
        return isHovering ? Color.accentColor.opacity(0.04) : .clear
    }

    private var parentDirectoryName: String {
        if pathDisplayMode == .fullPath {
            return pathDescription
        }

        if let parentDisplayName = currentMetadata.parentDisplayName {
            return parentDisplayName
        }

        let parent = url.deletingLastPathComponent()
        let name = parent.lastPathComponent
        return name.isEmpty ? parent.path : name
    }

    private var pathDescription: String {
        url.standardizedFileURL.path
    }

    private var accessibilityDescription: String {
        var parts = [displayName]
        parts.append(pathDescription)
        if currentMetadata.exists {
            if let bytes = loadedBytes {
                parts.append(StorageFormatting.bytes(bytes))
            }
        } else {
            parts.append("Missing")
        }
        if let date = currentMetadata.modifiedAt {
            parts.append("Modified \(date.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: ", ")
    }

    private var previewAction: (() -> Void)? {
        guard let onPreview else { return nil }
        return {
            isFocused = true
            onPreview()
        }
    }

    private func loadMetadataIfNeeded() async {
        guard loadsMissingMetadata, metadata == nil else { return }
        let url = url
        let precomputed = precomputedBytes
        let categoryKind = findingKind
        let task = Task.detached(priority: .utility) {
            DetailFileMetadata.load(for: url, precomputedBytes: precomputed, findingKind: categoryKind)
        }
        // Scrolling a row away cancels its load, so off-screen rows stop measuring folders.
        let loaded = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled else { return }
        loadedMetadata = loaded
    }

    private func previewFromKeyboard() -> KeyPress.Result {
        guard let onPreview else { return .ignored }
        onPreview()
        return .handled
    }
}

private struct FileRowPreviewControl: View {
    let url: URL
    let findingKind: StorageFindingKind?
    let isFocused: Bool
    let isHovering: Bool
    let onPreview: (() -> Void)?

    var body: some View {
        if let onPreview {
            Button(action: onPreview) {
                thumbnailView
            }
            .buttonStyle(.plain)
            .help("Preview \(url.lastPathComponent)")
            .accessibilityLabel("Preview \(url.lastPathComponent)")
        } else {
            iconView
        }
    }

    private var thumbnailView: some View {
        MediaThumbnailView(
            url: url,
            sideLength: 80,
            displaySideLength: 40,
            cornerRadius: AppTheme.Radius.small,
            contentMode: .fill
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                .strokeBorder(thumbnailBorderColor, lineWidth: isFocused ? 2 : 1)
        }
    }

    private var iconView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                .fill(FileRowIconStyle.background(for: url, kind: findingKind))
                .frame(width: 36, height: 36)

            Image(systemName: FileRowIconStyle.symbol(for: url, kind: findingKind))
                .font(AppTheme.Typography.bodyIcon)
                .foregroundStyle(FileRowIconStyle.foreground(for: url, kind: findingKind))
        }
        .accessibilityHidden(true)
    }

    private var thumbnailBorderColor: Color {
        if isFocused {
            return AppTheme.accent.opacity(0.7)
        }
        // Adaptive: a black border disappears against dark-mode surfaces.
        return isHovering ? .secondary.opacity(0.5) : .primary.opacity(0.06)
    }
}

enum FileRowIconStyle {
    private static let symbolsByExtension: [String: String] = [
        "mov": "film.fill", "mp4": "film.fill", "m4v": "film.fill", "avi": "film.fill",
        "mkv": "film.fill", "webm": "film.fill",
        "jpg": "photo.fill", "jpeg": "photo.fill", "png": "photo.fill", "heic": "photo.fill",
        "tiff": "photo.fill", "raw": "photo.fill", "dng": "photo.fill", "gif": "photo.fill",
        "apk": "app.badge.fill", "aab": "app.badge.fill",
        "dmg": "opticaldisc.fill",
        "zip": "archivebox.fill", "tar": "archivebox.fill", "gz": "archivebox.fill",
        "7z": "archivebox.fill", "rar": "archivebox.fill",
        "log": "doc.text.fill", "crash": "doc.text.fill",
        "tmp": "doc.badge.clock.fill", "temp": "doc.badge.clock.fill",
        "mp3": "waveform", "wav": "waveform", "m4a": "waveform", "aac": "waveform", "flac": "waveform",
        "pdf": "doc.richtext.fill",
        "swift": "chevron.left.forwardslash.chevron.right",
        "py": "chevron.left.forwardslash.chevron.right",
        "js": "chevron.left.forwardslash.chevron.right",
        "ts": "chevron.left.forwardslash.chevron.right",
        "go": "chevron.left.forwardslash.chevron.right",
        "rs": "chevron.left.forwardslash.chevron.right",
        "java": "chevron.left.forwardslash.chevron.right",
        "kt": "chevron.left.forwardslash.chevron.right",
        "rb": "chevron.left.forwardslash.chevron.right"
    ]

    static func symbol(for url: URL) -> String {
        symbol(for: url, kind: nil)
    }

    static func symbol(for url: URL, kind: StorageFindingKind?) -> String {
        if let kindSymbol = symbol(for: kind) {
            return kindSymbol
        }
        if url.hasDirectoryPath {
            return "folder.fill"
        }
        return symbolsByExtension[url.pathExtension.lowercased()] ?? "doc.fill"
    }

    static func background(for url: URL) -> Color {
        background(for: url, kind: nil)
    }

    static func background(for url: URL, kind: StorageFindingKind?) -> Color {
        if let kindColor = color(for: kind) {
            return kindColor.opacity(0.12)
        }
        if url.hasDirectoryPath {
            return AppTheme.accent.opacity(0.12)
        }
        switch url.pathExtension.lowercased() {
        case "mov", "mp4", "m4v", "avi", "mkv", "webm":
            return AppTheme.pink.opacity(0.12)
        case "jpg", "jpeg", "png", "heic", "tiff", "raw", "dng", "gif":
            return AppTheme.rose.opacity(0.12)
        case "apk", "aab":
            return AppTheme.orange.opacity(0.12)
        case "dmg":
            return AppTheme.violet.opacity(0.12)
        case "zip", "tar", "gz", "7z", "rar":
            return AppTheme.indigo.opacity(0.12)
        case "log", "crash", "tmp", "temp":
            return AppTheme.orange.opacity(0.12)
        case "swift", "py", "js", "ts", "go", "rs", "java", "kt", "rb":
            return AppTheme.mint.opacity(0.12)
        default:
            return .secondary.opacity(0.08)
        }
    }

    static func foreground(for url: URL) -> Color {
        foreground(for: url, kind: nil)
    }

    static func foreground(for url: URL, kind: StorageFindingKind?) -> Color {
        if let kindColor = color(for: kind) {
            return kindColor
        }
        if url.hasDirectoryPath {
            return AppTheme.accent
        }
        switch url.pathExtension.lowercased() {
        case "mov", "mp4", "m4v", "avi", "mkv", "webm":
            return AppTheme.pink
        case "jpg", "jpeg", "png", "heic", "tiff", "raw", "dng", "gif":
            return AppTheme.rose
        case "apk", "aab":
            return AppTheme.orange
        case "dmg":
            return AppTheme.violet
        case "zip", "tar", "gz", "7z", "rar":
            return AppTheme.indigo
        case "log", "crash", "tmp", "temp":
            return AppTheme.orange
        case "swift", "py", "js", "ts", "go", "rs", "java", "kt", "rb":
            return AppTheme.mint
        default:
            return .secondary
        }
    }

    private static func symbol(for kind: StorageFindingKind?) -> String? {
        switch kind {
        case .iosDeviceSupport:
            return "iphone"
        case .none, .some:
            return nil
        }
    }

    private static func color(for kind: StorageFindingKind?) -> Color? {
        switch kind {
        case .iosDeviceSupport:
            return AppTheme.accent
        case .none, .some:
            return nil
        }
    }
}
