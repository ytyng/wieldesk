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

    /// macOS begins to enter some time after it was asked to, and may not do it
    /// at all. So this is no phase: the window is still a normal one.
    private var isAskedToEnter = false

    public init() {}

    /// Whether the window is in full screen, or on its way there or back.
    public var isInvolved: Bool { phase != .window || isAskedToEnter }

    public var isChanging: Bool { phase == .entering || phase == .leaving }

    /// Whether the window should be toggled at this moment. Never true in a
    /// normal window, which a toggle would bring into full screen.
    public var hasToLeaveNow: Bool { phase == .fullScreen && isAskedToLeave }

    /// Whether the window stays as it is, so that a sheet can come up.
    public var isSettled: Bool { phase == .window || (phase == .fullScreen && !isAskedToLeave) }

    /// The window was asked to change between normal and full screen.
    public mutating func toggle() {
        guard phase == .window else { return }
        isAskedToEnter = true
        isAskedToLeave = false
    }

    public mutating func leave() {
        isAskedToLeave = isInvolved
    }

    /// A request made while entering survives: only reaching the normal window,
    /// or failing to, answers it.
    public mutating func move(to phase: Phase) {
        let isAnswered = phase == .window || (self.phase == .leaving && phase == .fullScreen)
        if isAnswered { isAskedToLeave = false }
        isAskedToEnter = false
        self.phase = phase
    }
}
