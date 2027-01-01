import AppKit
import WieldeskCore

/// Keeps the text of both clipboards the same while a session window is active.
@MainActor
final class Clipboard {
    private let pasteboard = NSPasteboard.general
    /// The pasteboard change both sides have.
    private var sharedChange: Int?

    /// Password managers mark what should not be passed around
    /// (http://nspasteboard.org).
    private static let privateTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")
    ]

    /// - Returns: false if there is a new text, but the session cannot carry it.
    func send(to session: RemoteSession) -> Bool {
        guard pasteboard.changeCount != sharedChange else { return true }
        sharedChange = pasteboard.changeCount
        guard pasteboard.availableType(from: Self.privateTypes) == nil,
              let text = pasteboard.string(forType: .string), !text.isEmpty else { return true }
        return session.sendClipboard(text)
    }

    func receive(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Or it would be sent straight back.
        sharedChange = pasteboard.changeCount
    }

    /// A new session knows nothing of the last one's clipboard.
    func forget() {
        sharedChange = nil
    }
}
