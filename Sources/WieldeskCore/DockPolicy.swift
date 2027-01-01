/// Whether a session keeps the local Dock from sliding out at the edge of the
/// screen, where the pointer is meant for the remote one.
public enum DockPolicy {
    /// - Parameters:
    ///   - isAutoHiding: the user's Dock setting. A Dock that is always there is
    ///     left alone: it would vanish and come back with every change of the
    ///     active window, and the space for windows would change with it.
    ///   - fullScreen: there macOS has options of its own for the window, and
    ///     brings back afterwards what was set before. So nothing may be set
    ///     from the moment the window is asked to enter.
    public static func hidesDock(_ state: CaptureState, fullScreen: FullScreenState, isAutoHiding: Bool) -> Bool {
        state == .captured && isAutoHiding && !fullScreen.isInvolved
    }
}
