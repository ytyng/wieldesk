import AppKit
import WieldeskCore

/// Applies what the session windows want to keep away. The options belong to the
/// whole app and count for every display, but only while the app is active.
@MainActor
enum LocalInterfaceOptions {
    /// Several session windows report here, also those that are not active.
    private static weak var owner: AnyObject?
    private static var wanted: NSApplication.PresentationOptions = []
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
        let isChanged = wanted != options
        wanted = options
        apply()
        if isChanged || reason != lastReason {
            lastReason = reason
            log(reason)
        }
    }

    /// Also to be called when the app becomes active: the session that wanted
    /// something else may be gone by then.
    static func apply() {
        guard NSApp.presentationOptions != wanted else { return }
        switch LocalInterface.momentToChange(isAppActive: NSApp.isActive, hasKeyWindow: NSApp.keyWindow != nil) {
        case .now:
            NSApp.presentationOptions = wanted
        case .later:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if NSApp.isActive { NSApp.presentationOptions = wanted }
            }
        case .whenActive:
            break
        }
    }

    private static func log(_ reason: String) {
        let asked = wanted
        // macOS applies the options a little later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let inEffect = NSApp.currentSystemPresentationOptions
            logger.notice("""
            presentation: \(reason, privacy: .public), active \(NSApp.isActive), asked \(asked.rawValue), \
            app \(NSApp.presentationOptions.rawValue), system \(inEffect.rawValue)
            """)
        }
    }
}
