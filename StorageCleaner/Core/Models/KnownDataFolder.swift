import Foundation

/// Plain names for large folders that developer tools create under names that say nothing on
/// their own, such as `~/.codex/sessions`.
enum KnownDataFolder {
    private static let titlesByHomePath: [String: String] = [
        ".claude/projects": "Claude Code chat history",
        ".codex/sessions": "Codex chat history",
        ".gemini/antigravity/conversations": "Antigravity chat history",
        ".gemini/antigravity-browser-profile": "Antigravity browser profile",
        ".gemini/tmp": "Gemini CLI chat history",
        ".local/share/opencode": "OpenCode chat history and data",
        "Library/Application Support/MobileSync": "iPhone and iPad backups"
    ]

    /// The title for a known folder or anything inside one; `nil` when the folder isn't known.
    static func title(for url: URL, home: URL = UserHomeDirectory.url) -> String? {
        let homePath = home.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(homePath) else { return nil }
        let relative = path.dropFirst(homePath.count)
        return titlesByHomePath.first { relative == $0.key || relative.hasPrefix($0.key + "/") }?.value
    }
}
