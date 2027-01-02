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
    private var hasStarted = false
    private var waitingLinks: [URL] = []
    private var isShowingAlert = false
    /// Until when the app being opened again only means that the command line
    /// tool brought it to the front.
    private var quietUntil = Date.distantPast

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitConfirmation.install()
        list.showWindow(nil)
        store.reload()
        NSApp.activate()
        hasStarted = true
        listenForCommands()
        let waiting = waitingLinks
        waitingLinks = []
        waiting.forEach(follow)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        LocalInterfaceOptions.apply()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Also over open sessions: the list is the way to manage them without
        // the keyboard.
        let isFromCommand = quietUntil > Date()
        quietUntil = .distantPast
        if !isFromCommand { list.reveal() }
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

    private func connect(to connection: Connection, mode: WindowMode? = nil) {
        let controller = SessionWindowController(
            connection: connection,
            releaseShortcut: store.configuration.releaseShortcut,
            mode: mode,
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

    // MARK: Links and the command line tool

    func application(_ application: NSApplication, open urls: [URL]) {
        // At the start they come before the configuration was read.
        if hasStarted { urls.forEach(follow) } else { waitingLinks += urls }
    }

    /// A page may open many links: while one waits for an answer, the others
    /// are dropped.
    private func follow(_ link: URL) {
        guard !isShowingAlert else { return }
        do {
            let request = try OpenRequest(link: link)
            if let problem = open(request, isLink: true) { refuse(problem, title: "This link cannot be opened.") }
        } catch {
            refuse((error as? LinkError ?? .malformed).reason, title: "This link cannot be opened.")
        }
    }

    private func listenForCommands() {
        do {
            let isListening = try CommandSocket.listen { [weak self] command in
                // The tool waits for the answer, but the app may be busy.
                let answer = Answer()
                let isAnswered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    guard answer.claim() else { return }
                    Task { @MainActor [weak self] in
                        answer.value = await self?.take(command) ?? AppAnswer()
                        isAnswered.signal()
                    }
                }
                if isAnswered.wait(timeout: .now() + 5) == .timedOut {
                    // What was reported as not done must not happen later.
                    if answer.claim() { return AppAnswer(problem: "Wieldesk is busy. Try again.") }
                    isAnswered.wait()
                }
                return answer.value
            }
            if !isListening { logger.notice("another copy of Wieldesk takes the commands") }
        } catch {
            logger.error("no commands from the command line tool: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Written before the semaphore is signalled, and read after it.
    private final class Answer: @unchecked Sendable {
        var value = AppAnswer()
        private let lock = NSLock()
        private var isClaimed = false

        /// - Returns: true for the first caller only.
        func claim() -> Bool {
            lock.withLock {
                defer { isClaimed = true }
                return !isClaimed
            }
        }
    }

    private func take(_ command: AppCommand) async -> AppAnswer {
        switch command {
        case .open(let request):
            let problem = open(request, isLink: false)
            if problem == nil { quietUntil = Date(timeIntervalSinceNow: 3) }
            return AppAnswer(problem: problem)
        case .keyMap(let request):
            return await take(request)
        }
    }

    private func take(_ request: KeyMapRequest) async -> AppAnswer {
        store.reload()
        await withCheckedContinuation { continuation in store.whenLoaded { continuation.resume() } }
        if store.problem != nil {
            return AppAnswer(problem: "The saved connections cannot be read. The connection list says why.")
        }
        guard let connection = store.configuration.connections.first(where: { $0.name == request.connection }) else {
            return AppAnswer(problem: "There is no saved connection \"\(request.connection)\".")
        }
        guard request.changesMap else {
            return AppAnswer(output: connection.keyMap.entries.map(\.text).joined(separator: "\n"))
        }
        return AppAnswer(problem: await store.updateKeyMap(of: request.connection, request.applied))
    }

    /// - Returns: what is wrong, as far as it is known at once.
    private func open(_ request: OpenRequest, isLink: Bool) -> String? {
        store.reload()
        guard store.isFetching else { return openNow(request, isLink: isLink) }
        store.whenLoaded { [weak self] in
            guard let self, let problem = openNow(request, isLink: isLink) else { return }
            refuse(problem, title: "The connection was not opened.")
        }
        return nil
    }

    private func openNow(_ request: OpenRequest, isLink: Bool) -> String? {
        // A name would be taken for a host.
        if store.problem != nil, request.needsSavedConnections {
            list.reveal()
            return "The saved connections cannot be read. The connection list says why."
        }
        switch request.resolve(in: store.configuration.connections, isLink: isLink) {
        case .open(let connection): show(connection, as: request.window)
        // Not from within the system's call that brought the link.
        case .ask(let connection):
            guard !isShowingAlert else { return nil }
            isShowingAlert = true
            runModally { [self] in
                let isWanted = isConnectionWanted(connection)
                isShowingAlert = false
                if isWanted { show(connection, as: request.window) }
            }
        case .refuse(let problem): return problem
        }
        return nil
    }

    private func isConnectionWanted(_ connection: Connection) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Connect to \(connection.address)?"
        var lines = ["A link asks for a connection that is not one of your saved ones. Any web page can open such a link.", ""]
        lines.append("Computer: \(connection.protocol.rawValue)://\(connection.address)")
        if !connection.username.isEmpty { lines.append("User name: \(connection.username)") }
        if let ssh = connection.ssh { lines.append("Through the SSH server: \(ssh.text)") }
        alert.informativeText = lines.joined(separator: "\n")
        // The first button is the one for Return, which may be on its way when
        // this comes up.
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Connect")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func refuse(_ problem: String, title: String) {
        guard !isShowingAlert else { return }
        isShowingAlert = true
        runModally { [self] in
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = problem
            NSApp.activate()
            alert.runModal()
            isShowingAlert = false
        }
    }

    private func show(_ connection: Connection, as mode: WindowMode?) {
        let open = ConnectionRow.session(
            for: connection,
            saved: store.configuration.connections,
            sessions: sessions.map { (id: $0.id, connection: $0.connection) }
        )
        if let session = sessions.first(where: { $0.id == open }) {
            session.show(as: mode)
        } else {
            connect(to: connection, mode: mode)
        }
        NSApp.activate()
    }

    // MARK: Menu

    @objc func installCommand() { CommandInstaller.run() }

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
