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
}
