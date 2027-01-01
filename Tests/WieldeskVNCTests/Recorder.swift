import WieldeskCore
import XCTest
@testable import WieldeskVNC

/// Keeps what a session reports.
@MainActor
final class Recorder: RemoteSessionDelegate {
    let session: VNCSession
    private let credential: RemoteCredential?
    private(set) var state = RemoteSessionState.connecting
    private(set) var askedForUsername: [Bool] = []
    private(set) var framebuffer: RemoteFramebuffer?
    private(set) var clipboard: [String] = []
    private(set) var refusedClipboards = 0
    private let lock = NSLock()
    private nonisolated(unsafe) var rects: [CGRect] = []

    var updates: [CGRect] { lock.withLock { rects } }

    init(session: VNCSession, credential: RemoteCredential?) {
        self.session = session
        self.credential = credential
        session.delegate = self
    }

    func wait(seconds: TimeInterval = 10, until isDone: (Recorder) -> Bool) async {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !isDone(self), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func session(_ session: RemoteSession, didChange state: RemoteSessionState) {
        self.state = state
    }

    func session(
        _ session: RemoteSession,
        needsCredentialWithUsername needsUsername: Bool,
        reply: @escaping (RemoteCredential?) -> Void
    ) {
        askedForUsername.append(needsUsername)
        reply(credential)
    }

    func session(_ session: RemoteSession, didReplace framebuffer: RemoteFramebuffer) {
        self.framebuffer = framebuffer
    }

    func session(_ session: RemoteSession, didChange cursor: RemoteCursor?) {}

    func session(_ session: RemoteSession, didReceiveClipboard text: String) {
        clipboard.append(text)
    }

    func sessionDidRefuseClipboard(_ session: RemoteSession) {
        refusedClipboards += 1
    }

    nonisolated func session(_ session: RemoteSession, didUpdate rect: CGRect, of framebuffer: RemoteFramebuffer) {
        lock.withLock { rects.append(rect) }
    }
}
