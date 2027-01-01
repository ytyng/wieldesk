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

    /// - Returns: nil if there is no new text to send.
    func send(to session: RemoteSession) -> RemoteClipboardResult? {
        guard pasteboard.changeCount != sharedChange else { return nil }
        sharedChange = pasteboard.changeCount
        guard pasteboard.availableType(from: Self.privateTypes) == nil,
              let text = pasteboard.string(forType: .string), !text.isEmpty else { return nil }
        return session.sendClipboard(text)
    }

    /// Whether something was copied here that the session does not have.
    var hasNews: Bool { pasteboard.changeCount != sharedChange }

    func receive(_ text: String) {
        // The local copy may hold more than text.
        if pasteboard.string(forType: .string) != text {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        // Or it would be sent straight back.
        sharedChange = pasteboard.changeCount
    }

    /// A new session knows nothing of the last one's clipboard.
    func forget() {
        sharedChange = nil
    }
}
