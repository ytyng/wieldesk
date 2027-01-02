// A window of another app at the lower left of a display. Prints when the app
// gets and loses the focus, and for each key a line that does not say which.
//
//   other-app DISPLAY
import AppKit

func say(_ text: String) {
    print(text)
    fflush(stdout)
}

final class KeyView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { say("key") }
}

final class Delegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let display = NSScreen.screens[Int(CommandLine.arguments[1])!].frame
        let frame = NSRect(x: display.minX + 200, y: display.minY + 200, width: 400, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = KeyView()
        window.makeFirstResponder(window.contentView)
        window.orderFrontRegardless()
        // macOS opens the window on the active display first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.setFrame(frame, display: true) }
        self.window = window
    }

    func applicationDidBecomeActive(_ notification: Notification) { say("active") }
    func applicationDidResignActive(_ notification: Notification) { say("inactive") }
}

let app = NSApplication.shared
_ = app.setActivationPolicy(.regular)
let delegate = Delegate()
app.delegate = delegate
app.run()
