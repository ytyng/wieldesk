import CoreGraphics
import Foundation

/// A key as the keyboard reports it. Protocols differ in what they send (VNC
/// the symbol, RDP the position), so both are here.
public struct RemoteKey: Equatable, Sendable {
    /// The macOS virtual key code: the position on the keyboard.
    public let keyCode: UInt16
    /// What the key types with Shift taken into account, but no other modifier.
    public let text: String?
    /// What it types without and with Shift, if that is known. Only for key
    /// maps, where the remote computer may have Shift when this Mac has not.
    public let plainText: String?
    public let shiftedText: String?

    public init(keyCode: UInt16, text: String? = nil, plainText: String? = nil, shiftedText: String? = nil) {
        self.keyCode = keyCode
        self.text = text
        self.plainText = plainText
        self.shiftedText = shiftedText
    }
}

public struct RemoteKeyEvent: Equatable, Sendable {
    public let key: RemoteKey
    public let isDown: Bool

    public init(key: RemoteKey, isDown: Bool) {
        self.key = key
        self.isDown = isDown
    }
}

public enum RemoteMouseButton: Sendable, CaseIterable {
    case left, middle, right
}

public struct RemotePointerEvent: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Also a drag: the buttons that are down stay down.
        case move
        case down(RemoteMouseButton)
        case up(RemoteMouseButton)
        /// Wheel steps. Positive is left and up, as in `NSEvent`.
        case scroll(x: Int, y: Int)
    }

    public let action: Action
    /// In pixels of the remote screen, from its top left.
    public let position: RemotePoint

    public init(action: Action, position: RemotePoint) {
        self.action = action
        self.position = position
    }
}

public struct RemotePoint: Equatable, Sendable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// The remote screen's pixels: 8 bits each of blue, green, red and alpha.
public protocol RemoteFramebuffer: AnyObject {
    var width: Int { get }
    var height: Int { get }
    /// Calls `body` with the first pixel and the bytes per row. Any thread.
    func read(_ body: (UnsafeRawPointer, Int) -> Void)
}

public struct RemoteCursor {
    public let image: CGImage
    public let hotSpot: CGPoint

    public init(image: CGImage, hotSpot: CGPoint) {
        self.image = image
        self.hotSpot = hotSpot
    }
}

public struct RemoteCredential: Equatable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

public enum RemoteSessionState: Equatable, Sendable {
    case connecting
    case connected
    /// Final: a session does not connect twice. Nil when it ended on request.
    case disconnected(RemoteSessionFailure?)
}

public enum RemoteClipboardResult: Equatable, Sendable {
    case sent
    /// The protocol cannot carry them.
    case unsupportedCharacters
    case tooLarge
}

/// One connection to a remote computer, whatever the protocol.
public protocol RemoteSession: AnyObject {
    /// Set it before connecting, and not again.
    var delegate: RemoteSessionDelegate? { get set }

    @MainActor func connect()
    /// Sends what is still queued, then closes the connection.
    @MainActor func disconnect()

    /// Callable from any thread; events arrive in the order of the calls.
    func send(_ event: RemoteKeyEvent)
    @MainActor func send(_ event: RemotePointerEvent)
    @MainActor func sendClipboard(_ text: String) -> RemoteClipboardResult
}

public protocol RemoteSessionDelegate: AnyObject {
    @MainActor func session(_ session: RemoteSession, didChange state: RemoteSessionState)
    /// - Parameter reply: call once, with nil to give up.
    @MainActor func session(
        _ session: RemoteSession,
        needsCredentialWithUsername needsUsername: Bool,
        reply: @escaping (RemoteCredential?) -> Void
    )
    /// The remote screen appeared or changed its size.
    @MainActor func session(_ session: RemoteSession, didReplace framebuffer: RemoteFramebuffer)
    /// Nil for the standard arrow.
    @MainActor func session(_ session: RemoteSession, didChange cursor: RemoteCursor?)
    @MainActor func session(_ session: RemoteSession, didReceiveClipboard text: String)
    /// The remote clipboard has a text that is too large to take.
    @MainActor func sessionDidRefuseClipboard(_ session: RemoteSession)
    /// Called on any thread, often: pixels in `rect` changed.
    func session(_ session: RemoteSession, didUpdate rect: CGRect, of framebuffer: RemoteFramebuffer)
}
