import AppKit
import WieldeskCore

/// ⌘Q asks before quitting. The menu's Quit item has no key equivalent and
/// quits at once when clicked. While a session captures the keyboard, ⌘Q goes
/// to the remote computer and never gets here.
@MainActor
final class QuitConfirmation {
    private var monitor: Any?
    /// The open question, so that a second ⌘Q answers it and two never stack.
    private var alert: NSAlert?

    /// AppKit calls local monitors before key equivalents reach a menu or a
    /// window, and a nil return drops the event.
    func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard QuitShortcut.matches(
                characters: event.characters,
                keyCode: event.keyCode,
                modifierBits: event.modifierFlags.rawValue
            ) else { return event }
            let isRepeat = event.isARepeat
            MainActor.assumeIsolated {
                self?.handleCommandQ(isRepeat: isRepeat)
            }
            return nil
        }
    }

    private func handleCommandQ(isRepeat: Bool) {
        // Holding ⌘Q must not answer the question it has just asked.
        guard !isRepeat else { return }
        let window = NSApp.keyWindow
        if let alert {
            // Another window may be in front of the question: show it first.
            if let parent = alert.window.sheetParent, window !== alert.window, window !== parent {
                parent.makeKeyAndOrderFront(nil)
            } else {
                finish(alert, with: .alertFirstButtonReturn)
            }
            return
        }
        // A sheet or modal alert that is already up would hide this one behind
        // it, and a second ⌘Q would then quit without the question being seen.
        if window?.sheetParent != nil || window?.attachedSheet != nil || NSApp.modalWindow != nil { return }
        ask(on: window)
    }

    private func ask(on window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "Quit Wieldesk?"
        alert.informativeText = "Press ⌘Q again to quit."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        self.alert = alert
        if let window {
            alert.beginSheetModal(for: window) { [weak self] response in
                self?.answered(response)
            }
        } else {
            answered(alert.runModal())
        }
    }

    private func finish(_ alert: NSAlert, with response: NSApplication.ModalResponse) {
        if let parent = alert.window.sheetParent {
            parent.endSheet(alert.window, returnCode: response)
        } else {
            NSApp.stopModal(withCode: response)
        }
    }

    private func answered(_ response: NSApplication.ModalResponse) {
        alert = nil
        if response == .alertFirstButtonReturn {
            NSApp.terminate(nil)
        }
    }
}
