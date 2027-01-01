import AppKit
import Carbon
import WieldeskCore

/// One window for one connection. It outlives its session: after a failure the
/// same window connects again.
@MainActor
final class SessionWindowController: NSWindowController, NSWindowDelegate, RemoteSessionDelegate {
    private let connection: Connection
    private let releaseShortcut: KeyShortcut
    private let onClose: (SessionWindowController) -> Void

    private nonisolated let remoteView: RemoteView
    private let statusBar = StatusBar()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let advice = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let reconnectButton = NSButton(title: "Connect Again", target: nil, action: nil)
    private let notice = NSStackView()

    private var session: RemoteSession?
    private var capture: KeyCapture?
    private let clipboard = Clipboard()
    private var conditions = CaptureConditions()
    private var captureState = CaptureState.inactive
    private var activeUntil = Date.distantPast
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var hasShownScreen = false
    private var noteEnd = Date.distantPast

    /// What the current attempt signs in with.
    private var credential: RemoteCredential?
    private var isCredentialToBeSaved = false
    /// What the prompt offers: the user's last choice, or on if there is a
    /// saved password to replace.
    private var wantsSaving = false
    /// False once a password was refused, so that it is not tried forever.
    private var mayUseStoredPassword = true
    private var needsUsername = true
    private var pendingReply: ((RemoteCredential?) -> Void)?
    private var isPrompting = false

    init(connection: Connection, releaseShortcut: KeyShortcut, onClose: @escaping (SessionWindowController) -> Void) {
        self.connection = connection
        self.releaseShortcut = releaseShortcut
        self.onClose = onClose
        remoteView = RemoteView(frame: .zero)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 528),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = connection.name
        window.subtitle = connection.address
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 320, height: 240)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = makeContent()
        window.center()
        window.makeFirstResponder(remoteView)
        connectViews()
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func makeContent() -> NSView {
        message.font = .systemFont(ofSize: 15, weight: .semibold)
        advice.textColor = .secondaryLabelColor
        for label in [message, advice] {
            label.alignment = .center
            label.preferredMaxLayoutWidth = 420
        }
        spinner.style = .spinning
        spinner.controlSize = .small
        reconnectButton.target = self
        reconnectButton.action = #selector(reconnect)
        notice.orientation = .vertical
        notice.spacing = 12
        notice.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        [spinner, message, advice, reconnectButton].forEach(notice.addArrangedSubview)
        notice.wantsLayer = true
        notice.layer?.cornerRadius = 10
        notice.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        // On black, whatever the system appearance is.
        notice.appearance = NSAppearance(named: .darkAqua)

        let content = NSView()
        for view in [remoteView, statusBar, notice] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            statusBar.topAnchor.constraint(equalTo: content.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            remoteView.topAnchor.constraint(equalTo: statusBar.bottomAnchor),
            remoteView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            remoteView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            remoteView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            notice.centerXAnchor.constraint(equalTo: remoteView.centerXAnchor),
            notice.centerYAnchor.constraint(equalTo: remoteView.centerYAnchor)
        ])
        return content
    }

    private func connectViews() {
        remoteView.onPointer = { [weak self] event in
            guard let self, conditions.isConnected else { return }
            session?.send(event)
        }
        remoteView.onKey = { [weak self] event in
            self?.capture?.handleWindowEvent(event) ?? false
        }
        remoteView.onClick = { [weak self] in
            self?.captureKeys()
        }
        statusBar.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .allow:
                // Puts the app in the list. macOS shows its own dialog only the
                // first time, so the settings are opened here as well.
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
                let settings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                if let url = URL(string: settings), !NSWorkspace.shared.open(url) {
                    logger.error("the Accessibility settings did not open")
                }
            case .tryAgain:
                conditions.hasTapFailed = false
                refresh()
            }
        }
    }

    // MARK: Connecting

    func start() {
        showWindow(nil)
        connect()
    }

    private func connect() {
        let session = Sessions.make(for: connection)
        session.delegate = self
        self.session = session
        capture = KeyCapture(session: session, releaseShortcut: releaseShortcut) { [weak self] in
            self?.conditions.isReleasedByUser = true
            self?.refresh()
        }
        clipboard.forget()
        show(message: "Connecting to \(connection.name)…", isBusy: true)
        session.connect()
    }

    @objc func reconnect(_ sender: Any?) {
        guard session == nil, !isPrompting else { return }
        connect()
    }

    @objc func disconnect(_ sender: Any?) {
        end()
    }

    /// Lets go of every key and button, then closes the connection.
    /// - Returns: whether there was one.
    @discardableResult
    func end() -> Bool {
        guard let session else { return false }
        remoteView.releaseButtons()
        // Before the session says so: nothing may be pressed after the key-ups.
        conditions.isConnected = false
        refresh()
        session.disconnect()
        return true
    }

    func session(_ session: RemoteSession, didChange state: RemoteSessionState) {
        guard session === self.session else { return }
        switch state {
        case .connecting:
            break
        case .connected:
            conditions.isConnected = true
            conditions.isReleasedByUser = false
            notice.isHidden = true
            if isCredentialToBeSaved, let credential, !PasswordStore.save(credential, for: connection) {
                show(note: "The Keychain did not take the password.")
            }
            isCredentialToBeSaved = false
            refresh()
        case .disconnected(let failure):
            conditions.isConnected = false
            refresh()
            self.session = nil
            capture = nil
            // Too late for the server, but the library waits for an answer.
            pendingReply?(nil)
            pendingReply = nil
            // The server gave up waiting for the password. The prompt stays, and
            // its answer connects again.
            guard !isPrompting else { return }
            ended(failure)
        }
    }

    private func ended(_ failure: RemoteSessionFailure?) {
        guard let failure else { return show(message: "Not connected to \(connection.name).") }
        logger.notice("session ended: \(String(describing: failure.kind), privacy: .public)")
        show(message: failure.title(host: connection.host), advice: failure.advice)
        if failure.kind == .authentication {
            credential = nil
            mayUseStoredPassword = false
            prompt(message: failure.title(host: connection.host))
        }
    }

    func session(
        _ session: RemoteSession,
        needsCredentialWithUsername needsUsername: Bool,
        reply: @escaping (RemoteCredential?) -> Void
    ) {
        guard session === self.session else { return reply(nil) }
        self.needsUsername = needsUsername
        if credential == nil, mayUseStoredPassword {
            if let password = connection.password {
                credential = RemoteCredential(username: connection.username, password: password)
            } else {
                credential = PasswordStore.credential(for: connection)
                wantsSaving = credential != nil
            }
        }
        // A server that suddenly wants only a password is not the one this
        // account was meant for.
        if credential?.username.isEmpty == needsUsername { credential = nil }
        if let credential {
            show(message: "Signing in to \(connection.name)…", isBusy: true)
            reply(credential)
        } else {
            pendingReply = reply
            prompt(message: nil)
        }
    }

    private func prompt(message: String?) {
        guard let window, !isPrompting else { return }
        isPrompting = true
        Forms.askForCredential(
            on: window,
            connection: connection,
            needsUsername: needsUsername,
            username: connection.username,
            wantsSaving: wantsSaving,
            // A second copy in the Keychain would never be looked at.
            canSave: connection.password == nil,
            message: message
        ) { [weak self] in self?.prompted($0) }
    }

    private func prompted(_ answer: Forms.CredentialAnswer?) {
        isPrompting = false
        let reply = pendingReply
        pendingReply = nil
        guard let answer else {
            reply?(nil)
            if session == nil { ended(nil) }
            return
        }
        credential = answer.credential
        isCredentialToBeSaved = answer.isToBeSaved
        wantsSaving = answer.isToBeSaved
        if let reply {
            show(message: "Signing in to \(connection.name)…", isBusy: true)
            reply(answer.credential)
        } else {
            connect()
        }
    }

    private func show(message: String, advice: String = "", isBusy: Bool = false) {
        self.message.stringValue = message
        self.advice.stringValue = advice
        self.advice.isHidden = advice.isEmpty
        spinner.isHidden = !isBusy
        if isBusy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        reconnectButton.isHidden = isBusy
        notice.isHidden = false
    }

    // MARK: Remote screen and clipboard

    func session(_ session: RemoteSession, didReplace framebuffer: RemoteFramebuffer) {
        guard session === self.session else { return }
        remoteView.show(framebuffer)
        guard !hasShownScreen, let window, !window.styleMask.contains(.fullScreen) else { return }
        hasShownScreen = true
        guard let screen = window.screen ?? NSScreen.main else { return }
        let barHeight = statusBar.fittingSize.height
        let available = window.contentRect(forFrameRect: screen.visibleFrame).size
        var size = DisplayGeometry.initialSize(
            screen: CGSize(width: framebuffer.width, height: framebuffer.height),
            available: CGSize(width: available.width, height: available.height - barHeight),
            backingScale: window.backingScaleFactor
        )
        size.height += barHeight
        window.setContentSize(size)
        window.center()
    }

    nonisolated func session(_ session: RemoteSession, didUpdate rect: CGRect, of framebuffer: RemoteFramebuffer) {
        remoteView.update(rect, of: framebuffer)
    }

    func session(_ session: RemoteSession, didChange cursor: RemoteCursor?) {
        remoteView.showCursor(cursor)
    }

    func session(_ session: RemoteSession, didReceiveClipboard text: String) {
        guard session === self.session else { return }
        // A text copied just before leaving the window still counts. After that
        // the clipboard is the local user's again.
        guard captureState.sendsKeys || activeUntil.timeIntervalSinceNow > -2 else { return }
        clipboard.receive(text)
    }

    // MARK: Keyboard

    private func captureKeys() {
        guard conditions.isReleasedByUser else { return }
        conditions.isReleasedByUser = false
        refresh()
    }

    @objc func toggleCapture(_ sender: Any?) {
        conditions.isReleasedByUser.toggle()
        refresh()
    }

    private func refresh() {
        conditions.hasPermission = AXIsProcessTrusted()
        conditions.isSecureInputOn = IsSecureEventInputEnabled()
        conditions.isAppActive = NSApp.isActive
        conditions.isWindowKey = window?.isKeyWindow ?? false
        var state = CaptureState(conditions)
        if capture?.apply(state) == false {
            logger.error("macOS refused the event tap")
            conditions.hasTapFailed = true
            state = CaptureState(conditions)
            _ = capture?.apply(state)
        }
        if state.sendsKeys, let session, !clipboard.send(to: session) {
            show(note: "The clipboard was not sent: it has characters this protocol cannot carry.")
        }
        if !state.sendsKeys, captureState.sendsKeys {
            activeUntil = Date()
            remoteView.releaseButtons()
        }
        captureState = state
        if noteEnd < Date() {
            statusBar.show(state, name: connection.name, shortcut: releaseShortcut)
        }
        statusBar.isHidden = false
        updateTimer()
    }

    private func show(note: String) {
        noteEnd = Date(timeIntervalSinceNow: 5)
        statusBar.showNote(note)
    }

    /// The permission and secure input change without a notification.
    private func updateTimer() {
        let isNeeded = conditions.isConnected && conditions.isWindowKey
        if isNeeded, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        } else if !isNeeded {
            timer?.invalidate()
            timer = nil
        }
    }

    private func observe() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (SessionWindowController) -> Void) {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    change(self)
                    self.refresh()
                }
            }
            observers.append((center, observer))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        on(.default, NSApplication.didBecomeActiveNotification) { $0.returned() }
        on(.default, NSApplication.didResignActiveNotification) { _ in }
        on(.default, NSMenu.didBeginTrackingNotification) { $0.conditions.isMenuOpen = true }
        on(.default, NSMenu.didEndTrackingNotification) { $0.conditions.isMenuOpen = false }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.conditions.isUserSessionActive = false }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.conditions.isUserSessionActive = true }
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.conditions.isUserSessionActive = false }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.conditions.isUserSessionActive = true }
    }

    /// Coming back to the window takes the keyboard again.
    private func returned() {
        conditions.isReleasedByUser = false
        conditions.hasTapFailed = false
    }

    // MARK: Window

    func windowDidBecomeKey(_ notification: Notification) {
        returned()
        refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        refresh()
    }

    func windowWillBeginSheet(_ notification: Notification) {
        conditions.hasSheet = true
        refresh()
    }

    func windowDidEndSheet(_ notification: Notification) {
        conditions.hasSheet = false
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        end()
        timer?.invalidate()
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        // Stops the view's display link, which holds on to the view.
        window?.contentView = nil
        onClose(self)
    }
}

extension SessionWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(reconnect): return session == nil && !isPrompting
        case #selector(disconnect): return session != nil
        case #selector(toggleCapture):
            menuItem.title = conditions.isReleasedByUser ? "Send Keys to Remote" : "Release Keys"
            return conditions.isConnected
        default: return true
        }
    }
}
