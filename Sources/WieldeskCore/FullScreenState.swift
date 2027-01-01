/// Where a window is between normal and full screen, and whether it has to
/// leave. macOS ignores a request during the animation, so one that comes then
/// waits here for its end.
public struct FullScreenState: Equatable, Sendable {
    public enum Phase: Sendable {
        case window
        case entering
        case fullScreen
        case leaving
    }

    public private(set) var phase = Phase.window
    public private(set) var isAskedToLeave = false

    public init() {}

    public var isChanging: Bool { phase == .entering || phase == .leaving }

    /// Whether the window should be toggled at this moment. Never true in a
    /// normal window, which a toggle would bring into full screen.
    public var hasToLeaveNow: Bool { phase == .fullScreen && isAskedToLeave }

    /// Whether the window stays as it is, so that a sheet can come up.
    public var isSettled: Bool { !isChanging && !isAskedToLeave }

    public mutating func leave() {
        isAskedToLeave = phase != .window
    }

    /// A request made while entering survives: only reaching the normal window,
    /// or failing to, answers it.
    public mutating func move(to phase: Phase) {
        let isAnswered = phase == .window || (self.phase == .leaving && phase == .fullScreen)
        if isAnswered { isAskedToLeave = false }
        self.phase = phase
    }
}
