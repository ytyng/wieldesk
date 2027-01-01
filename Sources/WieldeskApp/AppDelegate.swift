import AppKit
import WieldeskCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let file = ConfigurationFile.standard
    private let quitConfirmation = QuitConfirmation()
    private lazy var list = ConnectionListController(file: file) { [weak self] in self?.connect(to: $0) }
    private var sessions: [SessionWindowController] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitConfirmation.install()
        list.showWindow(nil)
        NSApp.activate()
        if let target = LaunchArguments.connectTarget(CommandLine.arguments) { connect(toTarget: target) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { list.showWindow(nil) }
        return true
    }

    /// Gives the key-ups and the goodbye of open sessions time to leave.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let ending = sessions.filter { $0.end() }
        guard !ending.isEmpty else { return .terminateNow }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func connect(toTarget target: String) {
        let saved = (try? file.load().connections) ?? []
        guard let connection = LaunchArguments.connection(for: target, in: saved) else {
            let alert = NSAlert()
            alert.messageText = "\"\(target)\" is not an address."
            alert.informativeText = "Use --connect with the name of a connection, or with a host such as computer.local:5900."
            alert.runModal()
            return
        }
        connect(to: connection)
    }

    private func connect(to connection: Connection) {
        // An invalid file is reported in the list; the shortcut still has to exist.
        let shortcut = (try? file.load().releaseShortcut) ?? .defaultRelease
        let controller = SessionWindowController(connection: connection, releaseShortcut: shortcut) { [weak self] closed in
            self?.sessions.removeAll { $0 === closed }
        }
        sessions.append(controller)
        controller.start()
    }

    // MARK: Menu

    @objc func showAbout() { AboutWindow.show() }
    @objc func showLicenses() { LicenseWindow.show() }
    @objc func showConnections() { list.showWindow(nil) }

    @objc func newConnection() {
        list.showWindow(nil)
        list.add()
    }

    @objc func showConfigurationFile() {
        let url = file.url
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        // Written with the defaults, so that there is something to edit.
        do {
            try file.update { _ in }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
