/// The parts of the local Mac that slide in at the edge of a display, where the
/// pointer is meant for the remote one.
public struct LocalInterface: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let dock = LocalInterface(rawValue: 1)
    public static let menuBar = LocalInterface(rawValue: 2)

    /// What a session keeps away.
    /// - Parameters:
    ///   - coversDisplay: whether the session is in full screen and active. Then
    ///     it does not matter who gets the keys.
    ///   - isDockAutoHiding: the user's Dock setting. Next to a normal window, a
    ///     Dock that is always there is left alone: it would vanish and come back
    ///     with every change of the active window, and the space for windows
    ///     would change with it.
    public static func hidden(_ state: CaptureState, coversDisplay: Bool, isDockAutoHiding: Bool) -> LocalInterface {
        if coversDisplay { return [.dock, .menuBar] }
        return state == .captured && isDockAutoHiding ? .dock : []
    }

    public enum Moment: Equatable, Sendable {
        case now
        /// The app may be on its way out. Look again a little later.
        case later
        case whenActive
    }

    /// When the app may change what it keeps away.
    ///
    /// Never while another app is active: macOS 27 then draws the menu bar of the
    /// covered display again, and makes the app it belongs to the active one. The
    /// user clicked another window and could not type there. macOS suspends the
    /// setting for that time anyway.
    public static func momentToChange(isAppActive: Bool, hasKeyWindow: Bool) -> Moment {
        guard isAppActive else { return .whenActive }
        return hasKeyWindow ? .now : .later
    }
}
