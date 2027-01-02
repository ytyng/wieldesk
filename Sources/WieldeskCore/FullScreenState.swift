/// Whether a session covers the display, and what has to happen first. The
/// window cannot change under a sheet, so a request that meets one waits here.
public struct FullScreenState: Equatable, Sendable {
    public enum Exit: Equatable, Sendable {
        case none
        case now
        /// The sheet has to be closed, and `sheetEnded` tells how to go on.
        case afterSheet
    }

    public enum Step: Equatable, Sendable {
        case none
        case enter
        case leave
    }

    public private(set) var isOn = false
    private var startsWithFirstScreen: Bool
    private var hasToLeave = false

    /// - Parameter startsWithFirstScreen: full screen was asked for before
    ///   there was anything to show.
    public init(startsWithFirstScreen: Bool = false) {
        self.startsWithFirstScreen = startsWithFirstScreen
    }

    /// Whether the release shortcut means more than releasing the keys.
    public var takesShortcut: Bool { isOn || startsWithFirstScreen }

    /// Whether getting the keyboard back counts as the user's return. Not when
    /// it comes from a sheet that was closed to leave.
    public var takesKeysAgain: Bool { !hasToLeave }

    /// Whether to enter now that there is a remote screen.
    public func startsNow(hasScreen: Bool, hasSheet: Bool) -> Bool {
        startsWithFirstScreen && !isOn && hasScreen && !hasSheet
    }

    /// Full screen is asked for while there is nothing to show, or a question is
    /// open.
    public mutating func startLater() {
        if !isOn { startsWithFirstScreen = true }
    }

    /// - Returns: whether the window may cover the display now.
    public mutating func enter(hasSheet: Bool) -> Bool {
        guard !isOn, !hasSheet else { return false }
        isOn = true
        startsWithFirstScreen = false
        return true
    }

    public mutating func leave(hasSheet: Bool) -> Exit {
        guard isOn else { return .none }
        hasToLeave = hasSheet
        guard !hasSheet else { return .afterSheet }
        isOn = false
        return .now
    }

    /// The user does not want full screen, whether it is there or still to come.
    public mutating func cancelStart() {
        startsWithFirstScreen = false
    }

    public func sheetEnded(hasScreen: Bool) -> Step {
        if hasToLeave { return .leave }
        return startsNow(hasScreen: hasScreen, hasSheet: false) ? .enter : .none
    }
}
