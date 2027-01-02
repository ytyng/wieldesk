import Foundation

/// What decides where the keyboard goes while a session window exists.
public struct CaptureConditions: Equatable, Sendable {
    public var isConnected = false
    public var isWindowKey = false
    public var isAppActive = false
    public var hasSheet = false
    public var isMenuOpen = false
    /// False while the screen is locked or another user is switched in.
    public var isUserSessionActive = true
    /// Whether the user gave the keys to the session and has not taken them back.
    public private(set) var wantsKeys = false
    public var hasPermission = false
    /// Another app has asked for secure input: event taps get no keys.
    public var isSecureInputOn = false
    public var hasTapFailed = false

    private var lostAt = Date.distantPast
    private var unlockedAt = Date.distantPast
    /// The lock screen took the keyboard, and not the user.
    private var resumesAfterLock = false

    public init() {}

    // MARK: What the user does

    /// A click on the remote picture, or a command that says so.
    public mutating func giveKeys() {
        wantsKeys = true
        hasTapFailed = false
    }

    /// `bringsForward`: whether macOS activates a window for such a click. The
    /// other ones reach a window that stays behind, and must not count when the
    /// user comes back to it later.
    public mutating func clickedPicture(bringsForward: Bool) {
        guard bringsForward || (isWindowKey && isAppActive) else { return }
        giveKeys()
    }

    /// The release shortcut, a click on the title bar, or leaving full screen.
    public mutating func takeKeysBack() {
        wantsKeys = false
        resumesAfterLock = false
        lostAt = .distantPast
    }

    /// The window got the keyboard. In a normal window this may be a click on
    /// the title bar or a switch of the app, which is no reason to send keys.
    /// In full screen there is nothing else the user could want.
    public mutating func gotKeyboard(inFullScreen: Bool, at date: Date = Date()) {
        let isUnlocking = !isUserSessionActive || date.timeIntervalSince(unlockedAt) < Self.lockDelay
        if inFullScreen || (resumesAfterLock && isUnlocking) { giveKeys() }
        resumesAfterLock = false
        lostAt = .distantPast
    }

    /// Another window or app got the keyboard. A sheet and the lock screen give
    /// it back.
    public mutating func lostKeyboard(at date: Date = Date()) {
        guard !hasSheet || !isAppActive, wantsKeys else { return }
        wantsKeys = false
        if isUserSessionActive { lostAt = date } else { resumesAfterLock = true }
    }

    /// The screen was locked, or another user is at it.
    public mutating func lockedScreen(at date: Date = Date()) {
        guard isUserSessionActive else { return }
        // The lock screen may take the keyboard before it is announced.
        resumesAfterLock = wantsKeys || date.timeIntervalSince(lostAt) < Self.lockDelay
        // Only the return right after unlocking gives the keys again.
        wantsKeys = false
        isUserSessionActive = false
    }

    public mutating func unlockedScreen(at date: Date = Date()) {
        guard !isUserSessionActive else { return }
        isUserSessionActive = true
        unlockedAt = date
        // Or the keyboard comes back a little later.
        if resumesAfterLock, isWindowKey, isAppActive { giveKeys() }
    }

    private static let lockDelay: TimeInterval = 2
}

public enum CaptureState: Equatable, Sendable {
    /// Keys are none of the session's business now.
    case inactive
    /// The window is active, but the keys stay on this Mac.
    case released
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
        if !conditions.wantsKeys {
            self = .released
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
        case .limited, .released: true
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
        case .inactive, .released: false
        }
    }
}
