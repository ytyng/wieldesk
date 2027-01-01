import AppKit

/// Keeps the Dock away for the window that has the keyboard. The setting belongs
/// to the whole app, and macOS applies it only while the app is active.
@MainActor
enum LocalDock {
    /// Several session windows report here, also those that are not active.
    private static weak var owner: AnyObject?

    /// The user's setting as it is now: the Dock's preferences change while
    /// Wieldesk runs.
    static var isAutoHiding: Bool {
        let dock = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(dock)
        return CFPreferencesGetAppBooleanValue("autohide" as CFString, dock, nil)
    }

    static func setHidden(_ isHidden: Bool, for window: AnyObject) {
        if isHidden {
            owner = window
        } else if owner === window {
            owner = nil
        }
        // In full screen the options are macOS's, and it refuses some changes
        // with an exception.
        guard !NSApp.presentationOptions.contains(.fullScreen) else { return }
        let options: NSApplication.PresentationOptions = owner == nil ? [] : .hideDock
        if NSApp.presentationOptions != options { NSApp.presentationOptions = options }
    }
}
