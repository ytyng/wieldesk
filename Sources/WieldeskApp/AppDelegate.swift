import AppKit
import WieldeskCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = ConfigurationStore(file: .standard)
    private let quitConfirmation = QuitConfirmation()
    private lazy var list = ConnectionListController(
        store: store,
        sessions: { [weak self] in self?.sessions ?? [] },
        onConnect: { [weak self] in self?.connect(to: $0) }
    )
    private var sessions: [SessionWindowController] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitConfirmation.install()
        list.showWindow(nil)
        store.reload()
        NSApp.activate()
        if let target = LaunchArguments.connectTarget(CommandLine.arguments) {
            store.whenLoaded { [weak self] in
                guard let self else { return }
                // Without the saved connections a name would be taken for a
                // host. The list says what is wrong.
                if store.isExternal, store.problem != nil { return }
                connect(toTarget: target)
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        LocalInterfaceOptions.apply()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Also over open sessions: the list is the way to manage them without
        // the keyboard.
        list.reveal()
        return false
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
        guard let connection = LaunchArguments.connection(for: target, in: store.configuration.connections) else {
            let alert = NSAlert()
            alert.messageText = "\"\(target)\" is not an address."
            alert.informativeText = "Use --connect with the name of a connection, or with a host such as computer.local:5900."
            alert.runModal()
            return
        }
        connect(to: connection, inFullScreen: LaunchArguments.wantsFullScreen(CommandLine.arguments))
    }

    private func connect(to connection: Connection, inFullScreen: Bool = false) {
        let controller = SessionWindowController(
            connection: connection,
            releaseShortcut: store.configuration.releaseShortcut,
            startsInFullScreen: inFullScreen,
            onChange: { [weak self] in self?.list.sessionsChanged() },
            onClose: { [weak self] closed in
                self?.sessions.removeAll { $0 === closed }
                self?.list.sessionsChanged()
            }
        )
        sessions.append(controller)
        list.sessionsChanged(selecting: controller.id)
        controller.start()
    }

    // MARK: Menu

    @objc func showAbout() { AboutWindow.show() }
    @objc func showLicenses() { LicenseWindow.show() }
    @objc func showConnections() { list.reveal() }

    @objc func newConnection() {
        list.reveal()
        list.add()
    }

    @objc func showConfigurationFile() {
        let url = store.file.url
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        // Written with the defaults, so that there is something to edit.
        do {
            try store.file.update { _ in }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
