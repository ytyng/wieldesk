import AppKit
import WieldeskCore

/// Applies what the session windows want to keep away. The options belong to the
/// whole app and count for every display, but only while the app is active.
@MainActor
enum LocalInterfaceOptions {
    /// Several session windows report here, also those that are not active.
    private static weak var owner: AnyObject?
    private static var lastReason = ""

    /// The user's setting as it is now: the Dock's preferences change while
    /// Wieldesk runs.
    static var isDockAutoHiding: Bool {
        let dock = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(dock)
        return CFPreferencesGetAppBooleanValue("autohide" as CFString, dock, nil)
    }

    /// - Parameter reason: for the log.
    static func hide(_ parts: LocalInterface, for window: AnyObject, reason: String) {
        if !parts.isEmpty {
            owner = window
        } else if owner === window {
            owner = nil
        } else if owner != nil {
            return
        }
        // macOS refuses to hide the menu bar alone, with an exception.
        var options: NSApplication.PresentationOptions = []
        if parts.contains(.dock) { options.insert(.hideDock) }
        if parts.contains(.menuBar) { options.formUnion([.hideDock, .hideMenuBar]) }
        let isChanged = NSApp.presentationOptions != options
        if isChanged { NSApp.presentationOptions = options }
        guard isChanged || reason != lastReason else { return }
        lastReason = reason
        // macOS applies the options a little later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let inEffect = NSApp.currentSystemPresentationOptions
            logger.notice("""
            presentation: \(reason, privacy: .public), asked \(options.rawValue), \
            app \(NSApp.presentationOptions.rawValue), system \(inEffect.rawValue)
            """)
        }
    }
}
