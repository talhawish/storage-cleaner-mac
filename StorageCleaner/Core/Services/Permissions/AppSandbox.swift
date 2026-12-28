import Foundation

/// Whether this process runs inside the App Sandbox. The App Store build does; `swift run` and
/// unsigned debug builds don't, so they can read folders without the user picking them first.
enum AppSandbox {
    static let isActive = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
}
