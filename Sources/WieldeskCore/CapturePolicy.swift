/// What decides where the keyboard goes while a session window exists.
public struct CaptureConditions: Equatable, Sendable {
    public var isConnected = false
    public var isWindowKey = false
    public var isAppActive = false
    public var hasSheet = false
    public var isMenuOpen = false
    /// False while the screen is locked or another user is switched in.
    public var isUserSessionActive = true
    /// The user pressed the release shortcut and has not come back since.
    public var isReleasedByUser = false
    public var hasPermission = false
    /// Another app has asked for secure input: event taps get no keys.
    public var isSecureInputOn = false
    public var hasTapFailed = false

    public init() {}
}

public enum CaptureState: Equatable, Sendable {
    /// Keys are none of the session's business now.
    case inactive
    case releasedByUser
    /// Every key goes to the remote computer and to nothing else.
    case captured
    /// Keys reach the remote computer, but macOS and other apps act on
    /// shortcuts first.
    case limited(Limit)

    public enum Limit: Equatable, Sendable {
        case needsPermission
        case secureInput
        case tapFailed
    }

    public init(_ conditions: CaptureConditions) {
        guard conditions.isConnected, conditions.isWindowKey, conditions.isAppActive, !conditions.hasSheet,
              !conditions.isMenuOpen, conditions.isUserSessionActive else {
            self = .inactive
            return
        }
        if conditions.isReleasedByUser {
            self = .releasedByUser
        } else if !conditions.hasPermission {
            self = .limited(.needsPermission)
        } else if conditions.hasTapFailed {
            self = .limited(.tapFailed)
        } else if conditions.isSecureInputOn {
            self = .limited(.secureInput)
        } else {
            self = .captured
        }
    }

    /// Whether the user has to know it even where there is no room for a line of
    /// its own, in full screen.
    public var needsAttention: Bool {
        switch self {
        case .limited, .releasedByUser: true
        case .captured, .inactive: false
        }
    }

    /// The tap stays in place under secure input, so that it works again the
    /// moment the other app lets go.
    public var wantsTap: Bool {
        self == .captured || self == .limited(.secureInput)
    }

    /// Whether keys go to the remote computer at all. Keys the tap did not take
    /// then arrive as ordinary events of the window.
    public var sendsKeys: Bool {
        switch self {
        case .captured, .limited: true
        case .inactive, .releasedByUser: false
        }
    }
}
