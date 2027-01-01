import Foundation

/// What macOS calls the permission to take keys before other apps, which
/// depends on its version.
public struct CapturePermission: Equatable, Sendable {
    /// The page below System Settings > Privacy & Security.
    public let name: String
    /// What to choose there.
    public let choice: String

    /// The same address leads to the page under either name. Since macOS 27.3
    /// the page that is called Accessibility is another one, for screen readers
    /// and the like, and does not list this app.
    public static let settingsAddress = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    public init(macOS version: OperatingSystemVersion) {
        if (version.majorVersion, version.minorVersion) >= (27, 3) {
            name = "System & App Protection Override"
            choice = "add Wieldesk with + and allow the entire Mac"
        } else {
            name = "Accessibility"
            choice = "turn Wieldesk on"
        }
    }

    public static let current = CapturePermission(macOS: ProcessInfo.processInfo.operatingSystemVersion)
}
