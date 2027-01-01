/// What the connection list says about a session, and offers for it.
public struct SessionStatus: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case connecting
        case connected
        /// The window is still there after the end.
        case disconnected
        case failed
    }

    public var phase: Phase
    public var isFullScreen: Bool
    /// Something is asked in the session's window, which cannot change then.
    public var hasSheet: Bool

    public init(phase: Phase, isFullScreen: Bool = false, hasSheet: Bool = false) {
        self.phase = phase
        self.isFullScreen = isFullScreen
        self.hasSheet = hasSheet
    }

    public static func label(_ status: SessionStatus?) -> String {
        guard let status else { return "Not connected" }
        return switch status.phase {
        case .connecting: "Connecting…"
        case .connected: status.isFullScreen ? "Full screen" : "Connected"
        case .disconnected: "Disconnected"
        case .failed: "Failed"
        }
    }
}

public enum SessionAction: Equatable, Sendable {
    case connect, showWindow, enterFullScreen, leaveFullScreen, disconnect, reconnect, closeWindow

    public var title: String {
        switch self {
        case .connect: "Connect"
        case .showWindow: "Show Window"
        case .enterFullScreen: "Enter Full Screen"
        case .leaveFullScreen: "Leave Full Screen"
        case .disconnect: "Disconnect"
        case .reconnect: "Reconnect"
        case .closeWindow: "Close Window"
        }
    }
}

/// The three buttons for the selected connection. Each keeps its place, so that
/// a change of the state does not put another one under the pointer.
public struct SessionChoices: Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        public let action: SessionAction
        public let isEnabled: Bool
    }

    /// Return and the double click.
    public let main: Choice
    public let change: Choice
    public let end: Choice

    public var available: [SessionAction] {
        [main, change, end].filter(\.isEnabled).map(\.action)
    }

    /// - Parameter status: nil without a session.
    public init(_ status: SessionStatus?) {
        func choice(_ action: SessionAction, _ isEnabled: Bool = true) -> Choice {
            Choice(action: action, isEnabled: isEnabled)
        }
        guard let status else {
            main = choice(.connect)
            change = choice(.enterFullScreen, false)
            end = choice(.disconnect, false)
            return
        }
        main = choice(.showWindow)
        switch status.phase {
        case .connecting, .connected:
            // The way out is open whatever the state is.
            change = status.isFullScreen
                ? choice(.leaveFullScreen)
                : choice(.enterFullScreen, status.phase == .connected && !status.hasSheet)
            end = choice(.disconnect)
        case .disconnected, .failed:
            change = choice(.reconnect, !status.hasSheet)
            end = choice(.closeWindow)
        }
    }
}
