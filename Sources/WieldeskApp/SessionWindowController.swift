import AppKit
import Carbon
import WieldeskCore

private final class SessionWindow: NSWindow {
    enum Place {
        case titleBar
        case content(NSView?, bringsForward: Bool)
    }

    var onMouseDown: ((Place) -> Void)?

    /// Views do not see the click that makes their window the active one.
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), let place = place(of: event) {
            onMouseDown?(place)
        }
        super.sendEvent(event)
    }

    private func place(of event: NSEvent) -> Place? {
        guard let contentView, attachedSheet == nil else { return nil }
        let point = event.locationInWindow
        if styleMask.contains(.titled) {
            // There the mouse changes the size of the window.
            let isAtEdge = !NSRect(origin: .zero, size: frame.size).insetBy(dx: 4, dy: 4).contains(point)
            if isAtEdge { return nil }
            if point.y >= contentView.frame.maxY { return .titleBar }
        }
        let view = contentView.superview.flatMap { contentView.hitTest($0.convert(point, from: nil)) }
        let isPlain = event.type == .leftMouseDown && event.modifierFlags.isDisjoint(with: [.command, .control])
        return .content(view, bringsForward: isPlain)
    }

    // Without a title bar a window gets no keyboard unless it says so.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Keeps the double click on the title bar and Window > Zoom from pressing
    /// the green button, which stands for full screen here.
    override func performZoom(_ sender: Any?) {
        zoom(sender)
    }

    /// AppKit would move a window that covers the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        styleMask.contains(.titled) ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }
}

/// One window for one connection. It outlives its session: after a failure the
/// same window connects again.
@MainActor
final class SessionWindowController: NSWindowController, NSWindowDelegate, RemoteSessionDelegate {
    /// Stays the same whatever happens to the connection's name or its row.
    let id: ConnectionRow.SessionID
    private static var lastID = 0
    private(set) var connection: Connection
    /// The saved connection as it is now, for the next attempt.
    private var savedConnection: Connection?
    private let releaseShortcut: KeyShortcut
    private let onChange: () -> Void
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
    private let startsMaximized: Bool
    private var hasFitted = false
    private var screenSize: CGSize?
    private var phase = SessionStatus.Phase.connecting { didSet { reportChange() } }
    private var reportedStatus: SessionStatus?
    private var entersWhenRestored = false
    private var closesAfterSheet = false
    private var noteEnd = Date.distantPast

    private var fullScreen: FullScreenState
    /// The frame and style to go back to, while the window covers its display.
    private var normalWindow: (frame: NSRect, style: NSWindow.StyleMask)?
    /// Changing the style may take the keyboard from the window and give it back.
    private var isChangingStyle = false
    private var hasSheet: Bool { window?.attachedSheet != nil }
    private var shortcutMonitor: Any?
    /// A sheet that waits for the normal window.
    private var delayedPrompt: (() -> Void)?
    private var windowLayout: [NSLayoutConstraint] = []
    private var fullScreenLayout: [NSLayoutConstraint] = []
    private lazy var screenTop = remoteView.topAnchor.constraint(equalTo: remoteView.superview!.topAnchor)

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
    private var isPrompting = false { didSet { reportChange() } }

    init(
        connection: Connection,
        releaseShortcut: KeyShortcut,
        mode: WindowMode?,
        onChange: @escaping () -> Void,
        onClose: @escaping (SessionWindowController) -> Void
    ) {
        Self.lastID += 1
        id = Self.lastID
        self.onChange = onChange
        fullScreen = FullScreenState(startsWithFirstScreen: mode == .fullScreen)
        startsMaximized = mode == .maximized
        self.connection = connection
        self.releaseShortcut = releaseShortcut
        self.onClose = onClose
        remoteView = RemoteView(frame: .zero)
        let window = SessionWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 528),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.isReleasedWhenClosed = false
        // macOS's own full screen shows the local Dock at the edge, whatever the
        // app asks for. See enterFullScreen.
        window.collectionBehavior.insert(.fullScreenNone)
        window.contentMinSize = NSSize(width: 320, height: 240)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = makeContent()
        window.center()
        window.makeFirstResponder(remoteView)
        connectViews()
        window.onMouseDown = { [weak self] in self?.pressed($0) }
        showTitle()
        connectGreenButton()
        observe()
        observeShortcut()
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
        windowLayout = [
            statusBar.topAnchor.constraint(equalTo: content.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            remoteView.topAnchor.constraint(equalTo: statusBar.bottomAnchor)
        ]
        let narrow = statusBar.widthAnchor.constraint(equalToConstant: 0)
        narrow.priority = .init(1)
        fullScreenLayout = [
            screenTop,
            // Below the remote menu bar.
            statusBar.topAnchor.constraint(equalTo: remoteView.topAnchor, constant: 44),
            statusBar.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            statusBar.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -40),
            narrow
        ]
        NSLayoutConstraint.activate(windowLayout + [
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
            capture?.send(event)
        }
        remoteView.onKey = { [weak self] event in
            self?.capture?.handleWindowEvent(event) ?? false
        }
        statusBar.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .allow:
                // Puts the app in the list. macOS shows its own dialog only the
                // first time, so the settings are opened here as well.
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
                if let url = URL(string: CapturePermission.settingsAddress), !NSWorkspace.shared.open(url) {
                    logger.error("the settings did not open")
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
        if startsMaximized { maximize() }
        connect()
    }

    private func connect() {
        let session = Sessions.make(for: connection)
        session.delegate = self
        self.session = session
        capture = KeyCapture(session: session, releaseShortcut: releaseShortcut, map: connection.keyMap) { [weak self] in
            self?.releaseKeys()
        }
        clipboard.forget()
        if !fullScreen.isOn { conditions.takeKeysBack() }
        screenSize = nil
        show(message: "Connecting to \(connection.name)…", isBusy: true)
        phase = .connecting
        session.connect()
    }

    @objc func reconnect(_ sender: Any?) {
        guard session == nil, !isPrompting else { return }
        if let savedConnection {
            if savedConnection.username != connection.username || savedConnection.password != connection.password {
                credential = nil
                mayUseStoredPassword = true
            }
            connection = savedConnection
        }
        connect()
    }

    @objc func disconnect(_ sender: Any?) {
        // An answer to the question would connect again.
        if isPrompting, let sheet = window?.attachedSheet {
            window?.endSheet(sheet, returnCode: .cancel)
        } else {
            end()
        }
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
            phase = .connected
            notice.isHidden = true
            if fullScreen.isOn { showWayOut() }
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
            phase = failure == nil ? .disconnected : .failed
            // There is nothing to show any more, and the menu bar is needed.
            leaveFullScreen()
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
        let host = connection.ssh.map { "\(connection.host) via \($0.text)" } ?? connection.host
        show(message: failure.title(host: host), advice: failure.advice)
        if failure.kind == .authentication {
            credential = nil
            mayUseStoredPassword = false
            prompt(message: failure.title(host: host))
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
        guard !isPrompting else { return }
        isPrompting = true
        leaveFullScreen()
        if fullScreen.isOn {
            delayedPrompt = { [weak self] in self?.showPrompt(message: message) }
        } else {
            showPrompt(message: message)
        }
    }

    private func showPrompt(message: String?) {
        guard let window else { return }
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
        screenSize = CGSize(width: framebuffer.width, height: framebuffer.height)
        fitWindow()
        if fullScreen.startsNow(hasScreen: true, hasSheet: hasSheet) { enterFullScreen() }
    }

    /// Only for the first screen: after that the size is the user's choice. A
    /// window that was in full screen by then gets its size on leaving.
    private func fitWindow() {
        guard !hasFitted, !fullScreen.isOn, let screenSize, let window, let screen = window.screen ?? NSScreen.main else { return }
        hasFitted = true
        let barHeight = statusBar.fittingSize.height
        let available = window.contentRect(forFrameRect: screen.visibleFrame).size
        var size = DisplayGeometry.initialSize(
            screen: screenSize,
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
        guard session === self.session, sharesClipboard else { return }
        clipboard.receive(text)
    }

    func sessionDidRefuseClipboard(_ session: RemoteSession) {
        guard session === self.session, sharesClipboard else { return }
        show(note: "The remote clipboard was not taken: the text is too large.")
    }

    /// A text copied just before leaving the window still counts: a Mac looks at
    /// its pasteboard only every 1.5 seconds. After that, or once something was
    /// copied here, the clipboard is the local user's again.
    private var sharesClipboard: Bool {
        captureState.sendsKeys || (activeUntil.timeIntervalSinceNow > -4 && !clipboard.hasNews)
    }

    // MARK: Keyboard

    private func pressed(_ place: SessionWindow.Place) {
        switch place {
        case .titleBar: conditions.takeKeysBack()
        case .content(let view, let bringsForward) where view === remoteView:
            conditions.clickedPicture(bringsForward: bringsForward)
        case .content: return
        }
        refresh()
    }

    /// In full screen nothing of this Mac is in reach, so the same press gives
    /// back the normal window too.
    private func releaseKeys() {
        fullScreen.cancelStart()
        conditions.takeKeysBack()
        refresh()
        leaveFullScreen()
    }

    /// In full screen the release shortcut has to work whoever gets the keys:
    /// without the tap, without a session, and just before it begins. What the
    /// tap takes never comes here.
    private func observeShortcut() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isTaken = MainActor.assumeIsolated { self?.takesShortcut(event) ?? false }
            return isTaken ? nil : event
        }
    }

    private func takesShortcut(_ event: NSEvent) -> Bool {
        guard fullScreen.takesShortcut,
              releaseShortcut.matches(keyCode: event.keyCode, modifierBits: event.modifierFlags.rawValue) else {
            return false
        }
        guard event.window === window || event.window?.sheetParent === window else { return false }
        if !event.isARepeat { releaseKeys() }
        return true
    }

    @objc func toggleCapture(_ sender: Any?) {
        if conditions.wantsKeys { conditions.takeKeysBack() } else { conditions.giveKeys() }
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
        if state.sendsKeys, let session {
            switch clipboard.send(to: session) {
            case .unsupportedCharacters:
                show(note: "The clipboard was not sent: it has characters this protocol cannot carry.")
            case .tooLarge:
                show(note: "The clipboard was not sent: the text is too large.")
            case .sent, nil:
                break
            }
        }
        if !state.sendsKeys, captureState.sendsKeys {
            activeUntil = Date()
            remoteView.releaseButtons()
        }
        if state != captureState {
            logger.notice("keys: \(String(describing: state), privacy: .public)")
        }
        captureState = state
        updateLocalInterface()
        showStatus()
        updateTimer()
        reportChange()
    }

    private func updateLocalInterface() {
        let hidden = LocalInterface.hidden(
            captureState,
            // A sheet takes the keyboard, and must not bring the menu bar over it.
            coversDisplay: fullScreen.isOn && conditions.isAppActive
                && (conditions.isWindowKey || hasSheet),
            isDockAutoHiding: LocalInterfaceOptions.isDockAutoHiding
        )
        LocalInterfaceOptions.hide(hidden, for: self, reason: "keys \(captureState), full screen \(fullScreen.isOn)")
    }

    private func showStatus() {
        let hasNote = noteEnd > Date()
        if !hasNote { statusBar.show(captureState, name: connection.name, shortcut: releaseShortcut) }
        statusBar.setVisible(!fullScreen.isOn || (conditions.isConnected && (hasNote || captureState.needsAttention)))
    }

    private func show(note: String) {
        let duration: TimeInterval = 5
        noteEnd = Date(timeIntervalSinceNow: duration)
        statusBar.showNote(note)
        statusBar.setVisible(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) { [weak self] in
            self?.showStatus()
        }
    }

    // MARK: Full screen

    /// A window without a title bar over the whole display. In macOS's own full
    /// screen the app's presentation options have no effect: the Dock slides out
    /// at the edge, on every display.
    private func enterFullScreen() {
        guard let window, !window.isMiniaturized, window.screen != nil,
              fullScreen.enter(hasSheet: hasSheet) else { return }
        normalWindow = (window.frame, window.styleMask)
        conditions.giveKeys()
        changeStyle(to: .borderless)
        window.isMovable = false
        window.hasShadow = false
        window.backgroundColor = .black
        coverDisplay()
        changedFullScreen()
        if conditions.isConnected { showWayOut() }
    }

    private func showWayOut() {
        show(note: "Press \(releaseShortcut.symbols) to leave full screen and use this Mac's keys.")
    }

    private func leaveFullScreen() {
        guard let normalWindow, let window else { return }
        switch fullScreen.leave(hasSheet: hasSheet) {
        case .none: return
        case .afterSheet:
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            return
        case .now: break
        }
        self.normalWindow = nil
        conditions.takeKeysBack()
        changeStyle(to: normalWindow.style)
        window.isMovable = true
        window.hasShadow = true
        window.backgroundColor = .windowBackgroundColor
        // macOS forgets them with the title bar.
        showTitle()
        connectGreenButton()
        window.setFrame(normalWindow.frame, display: true)
        // Its display may be gone by now.
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(normalWindow.frame) }) { window.center() }
        changedFullScreen()
        fitWindow()
        let prompt = delayedPrompt
        delayedPrompt = nil
        prompt?()
    }

    private func changeStyle(to style: NSWindow.StyleMask) {
        // A session may end while the user types in another window.
        let hadKeyboard = window?.isKeyWindow ?? false
        isChangingStyle = true
        window?.styleMask = style
        // The change may have put this window in front.
        if hadKeyboard { window?.makeKeyAndOrderFront(nil) } else { NSApp.keyWindow?.orderFront(nil) }
        window?.makeFirstResponder(remoteView)
        isChangingStyle = false
    }

    private func changedFullScreen() {
        layOut()
        refresh()
    }

    private func connectGreenButton() {
        let button = window?.standardWindowButton(.zoomButton)
        button?.target = self
        button?.action = #selector(toggleRemoteFullScreen)
    }

    @objc func toggleRemoteFullScreen(_ sender: Any?) {
        if fullScreen.isOn { leaveFullScreen() } else { enterFullScreen() }
    }

    /// Also after the display changed its size, or is gone and macOS moved the
    /// window to another one.
    private func coverDisplay() {
        guard fullScreen.isOn, let window, let display = window.screen ?? NSScreen.main else { return }
        updateScreenTop()
        guard window.frame != display.frame else { return }
        window.setFrame(display.frame, display: true)
        updateScreenTop()
        // Another display is covered now.
        onChange()
    }

    /// Not from within a call of AppKit's that is still moving the window.
    private func coverDisplaySoon() {
        DispatchQueue.main.async { [weak self] in self?.coverDisplay() }
    }

    func windowDidChangeScreen(_ notification: Notification) {
        coverDisplaySoon()
    }

    private func layOut() {
        NSLayoutConstraint.deactivate(fullScreen.isOn ? windowLayout : fullScreenLayout)
        statusBar.isFloating = fullScreen.isOn
        NSLayoutConstraint.activate(fullScreen.isOn ? fullScreenLayout : windowLayout)
        updateScreenTop()
        showStatus()
    }

    private func updateScreenTop() {
        guard fullScreen.isOn, let window, let display = window.screen else { return }
        screenTop.constant = DisplayGeometry.topInset(
            windowTop: window.frame.maxY, displayTop: display.frame.maxY, housing: display.safeAreaInsets.top
        )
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
        on(.default, NSApplication.didBecomeActiveNotification) {
            $0.returned()
        }
        on(.default, NSApplication.didResignActiveNotification) {
            $0.conditions.isAppActive = false
            $0.conditions.lostKeyboard()
        }
        on(.default, NSMenu.didBeginTrackingNotification) { $0.conditions.isMenuOpen = true }
        on(.default, NSMenu.didEndTrackingNotification) { $0.conditions.isMenuOpen = false }
        on(.default, NSApplication.didChangeScreenParametersNotification) { $0.coverDisplaySoon() }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.conditions.lockedScreen() }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.conditions.unlockedScreen() }
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.conditions.lockedScreen() }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.conditions.unlockedScreen() }
    }

    private func returned() {
        // The shortcut was pressed over a sheet, which now gives the keyboard back.
        guard fullScreen.takesKeysAgain, window?.isKeyWindow == true, NSApp.isActive else { return }
        conditions.gotKeyboard(inFullScreen: fullScreen.isOn)
    }

    // MARK: For the connection list

    var status: SessionStatus {
        SessionStatus(phase: phase, isFullScreen: fullScreen.isOn, hasSheet: conditions.hasSheet || isPrompting)
    }

    /// In screen coordinates, or nil in a normal window.
    var coveredFrame: CGRect? { fullScreen.isOn ? window?.frame : nil }

    private func reportChange() {
        guard status != reportedStatus else { return }
        reportedStatus = status
        onChange()
    }

    /// The saved connection this session belongs to has changed, but not its
    /// server. What it signs in with counts from the next attempt on, and its
    /// key map at once.
    func adopt(_ saved: Connection) {
        savedConnection = saved
        connection.keyMap = saved.keyMap
        capture?.change(to: saved.keyMap)
        guard connection.name != saved.name else { return }
        connection.name = saved.name
        showTitle()
        showStatus()
    }

    /// Gives the window the keyboard.
    func bringToFront() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    /// The same connection was asked for again, from outside of the list.
    func show(as mode: WindowMode?) {
        if mode == .fullScreen, phase == .connected, !hasSheet {
            perform(.enterFullScreen)
            return
        }
        perform(.showWindow)
        switch mode {
        case .fullScreen: fullScreen.startLater()
        case .maximized: maximize()
        case nil: break
        }
        // Somebody who opens it wants to be connected.
        reconnect(nil)
    }

    /// As large as the local menu bar and Dock leave room for.
    private func maximize() {
        fullScreen.cancelStart()
        hasFitted = true
        leaveFullScreen()
        guard !fullScreen.isOn, let window, let screen = window.screen ?? NSScreen.main else { return }
        window.setFrame(screen.visibleFrame, display: true)
    }

    func perform(_ action: SessionAction) {
        switch action {
        case .connect, .showWindow:
            bringToFront()
            // The window may have been the active one already.
            returned()
            refresh()
        case .enterFullScreen:
            entersWhenRestored = window?.isMiniaturized ?? false
            bringToFront()
            if !entersWhenRestored { enterFullScreen() }
        case .leaveFullScreen:
            leaveFullScreen()
        case .disconnect:
            disconnect(nil)
        case .reconnect:
            bringToFront()
            reconnect(nil)
        case .closeWindow:
            // Whoever asked something gets an answer before the window is gone.
            guard let sheet = window?.attachedSheet else { window?.close(); return }
            closesAfterSheet = true
            window?.endSheet(sheet, returnCode: .cancel)
        }
    }

    private func showTitle() {
        window?.title = connection.name
        window?.subtitle = connection.place
    }

    // MARK: Window

    func windowDidDeminiaturize(_ notification: Notification) {
        guard entersWhenRestored else { return }
        entersWhenRestored = false
        bringToFront()
        enterFullScreen()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Leaving full screen with the keys released keeps them released.
        if !isChangingStyle { returned() }
        refresh()
    }

    func windowDidResignKey(_ notification: Notification) {
        if !isChangingStyle { conditions.lostKeyboard() }
        refresh()
    }

    func windowWillBeginSheet(_ notification: Notification) {
        conditions.hasSheet = true
        refresh()
    }

    func windowDidEndSheet(_ notification: Notification) {
        conditions.hasSheet = false
        refresh()
        // Not from within AppKit's own work on the sheet.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if closesAfterSheet { window?.close(); return }
            switch fullScreen.sheetEnded(hasScreen: screenSize != nil) {
            case .enter: enterFullScreen()
            case .leave: leaveFullScreen()
            case .none: break
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        end()
        timer?.invalidate()
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        shortcutMonitor.map(NSEvent.removeMonitor)
        shortcutMonitor = nil
        LocalInterfaceOptions.hide([], for: self, reason: "window closed")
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
        case #selector(toggleRemoteFullScreen):
            menuItem.title = fullScreen.isOn ? "Leave Full Screen" : "Enter Full Screen"
            return !hasSheet
        case #selector(toggleCapture):
            menuItem.title = conditions.wantsKeys ? "Release Keys" : "Send Keys to Remote"
            return conditions.isConnected
        default: return true
        }
    }
}
