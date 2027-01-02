import AppKit
import WieldeskCore

/// The first window: the saved connections, and what can be done with the open
/// sessions.
@MainActor
final class ConnectionListController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
    NSMenuDelegate {
    private let store: ConfigurationStore
    private let sessions: () -> [SessionWindowController]
    private let onConnect: (Connection) -> Void
    private var rows: [ConnectionRow] = []
    private var choices = SessionChoices(nil)

    private let table = NSTableView()
    private let problem = NSTextField(wrappingLabelWithString: "")
    private let empty = NSTextField(labelWithString: "No connections yet. Add one to begin.")
    private lazy var mainButton = actionButton([.connect, .showWindow])
    private lazy var changeButton = actionButton([.enterFullScreen, .leaveFullScreen, .reconnect])
    private lazy var endButton = actionButton([.disconnect, .closeWindow])
    private lazy var addButton = NSButton(title: "Add…", target: self, action: #selector(add))
    private lazy var editButton = NSButton(title: "Edit…", target: self, action: #selector(editSelection))
    private lazy var keysButton = NSButton(title: "Keys…", target: self, action: #selector(editKeys))
    private lazy var deleteButton = NSButton(title: "Delete…", target: self, action: #selector(deleteConnection))
    private lazy var reloadButton = NSButton(title: "Reload", target: self, action: #selector(reload))

    init(
        store: ConfigurationStore,
        sessions: @escaping () -> [SessionWindowController],
        onConnect: @escaping (Connection) -> Void
    ) {
        self.store = store
        self.sessions = sessions
        self.onConnect = onConnect
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        // macOS's full screen has presentation options of its own, which clash
        // with those of a session.
        window.collectionBehavior.insert(.fullScreenNone)
        window.title = "Wieldesk"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 420, height: 240)
        window.delegate = self
        window.contentView = makeContent()
        window.center()
        store.onChange = { [weak self] in self?.show() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func makeContent() -> NSView {
        let columns = [("name", "Name", 140), ("address", "Address", 190), ("status", "Status", 110)]
        for (identifier, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = CGFloat(width)
            column.minWidth = identifier == "status" ? 110 : 80
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(openClickedRow)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        problem.textColor = .systemRed
        problem.isSelectable = true
        empty.textColor = .secondaryLabelColor
        mainButton.keyEquivalent = "\r"
        let sessionButtons = NSStackView(views: [NSView(), endButton, changeButton, mainButton])
        let buttons = NSStackView(views: [addButton, editButton, keysButton, deleteButton, NSView(), reloadButton])
        let stack = NSStackView(views: [problem, scroll, sessionButtons, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let content = NSView()
        for view in [stack, empty] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            sessionButtons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        return content
    }

    /// As wide as its longest title, so that no button moves when one changes.
    private func actionButton(_ actions: [SessionAction]) -> NSButton {
        let button = NSButton(title: "", target: self, action: #selector(performChoice))
        let width = actions.map { action in
            button.title = action.title
            return button.fittingSize.width
        }.max() ?? 0
        button.widthAnchor.constraint(equalToConstant: width.rounded(.up)).isActive = true
        return button
    }

    /// - Parameters:
    ///   - session: to be selected.
    ///   - name: the new name of the selected connection.
    private func show(selecting session: ConnectionRow.SessionID? = nil, renamedTo name: String? = nil) {
        let selected = selection
        let open = sessions()
        rows = ConnectionRow.make(
            saved: store.configuration.connections, sessions: open.map { (id: $0.id, connection: $0.connection) }
        )
        for row in rows where row.isSaved {
            open.first { $0.id == row.session }?.adopt(row.connection)
        }
        problem.stringValue = store.problem ?? ""
        problem.isHidden = store.problem == nil
        table.reloadData()
        let row = rows.firstIndex { session != nil && $0.session == session }
            ?? ConnectionRow.index(of: selected, renamedTo: name, in: rows)
        if let row { table.selectRowIndexes([row], byExtendingSelection: false) }
        empty.stringValue = store.isFetching
            ? "Reading the connections… 1Password may ask you to approve."
            : "No connections yet. Add one to begin."
        empty.isHidden = !rows.isEmpty || store.problem != nil
        window?.subtitle = store.isSaving ? "Saving…" : ""
        updateButtons()
    }

    @objc func reload() {
        store.reload(fetchesAgain: true)
    }

    private var selection: ConnectionRow? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
    }

    private func session(of row: ConnectionRow?) -> SessionWindowController? {
        guard let id = row?.session else { return nil }
        return sessions().first { $0.id == id }
    }

    // MARK: Open sessions

    /// A session began, ended, or changed its state or its display.
    func sessionsChanged(selecting session: ConnectionRow.SessionID? = nil) {
        show(selecting: session)
        if window?.isVisible == true { moveToFreeDisplay() }
    }

    /// Brings the list up where no session covers it, if there is such a display.
    func reveal() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        moveToFreeDisplay()
        showWindow(nil)
    }

    private func moveToFreeDisplay() {
        guard let window else { return }
        let covered = sessions().compactMap(\.coveredFrame)
        let displays = NSScreen.screens.map {
            ListPlacement.Display(frame: $0.frame, usable: $0.visibleFrame, isCovered: covered.contains($0.frame))
        }
        let frame = ListPlacement.newFrame(list: window.frame, displays: displays, pointer: NSEvent.mouseLocation)
        if let frame { window.setFrame(frame, display: true) }
    }

    @objc private func performChoice(_ sender: NSButton) {
        switch sender {
        case mainButton: perform(choices.main.action)
        case changeButton: perform(choices.change.action)
        default: perform(choices.end.action)
        }
    }

    /// Not for a double click on a header or below the rows.
    @objc private func openClickedRow() {
        if table.clickedRow >= 0 { perform(choices.main.action) }
    }

    /// On the selected row, if that is still possible.
    private func perform(_ action: SessionAction) {
        let session = session(of: selection)
        guard let selection, SessionChoices(session?.status).available.contains(action) else { return }
        guard let session else { return onConnect(selection.connection) }
        session.perform(action)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard table.clickedRow >= 0 else { return }
        // So that the row is known while the list changes under the menu.
        table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
        for action in choices.available {
            let item = menu.addItem(withTitle: action.title, action: #selector(performMenuItem), keyEquivalent: "")
            item.target = self
            item.representedObject = action
        }
        guard store.canEdit, selection?.isSaved == true else { return }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Edit…", action: #selector(editSelection), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Keys…", action: #selector(editKeys), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Delete…", action: #selector(deleteConnection), keyEquivalent: "").target = self
    }

    @objc private func performMenuItem(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? SessionAction { perform(action) }
    }

    private func updateButtons() {
        addButton.isEnabled = store.canEdit
        [editButton, keysButton, deleteButton].forEach { $0.isEnabled = store.canEdit && selection?.isSaved == true }
        choices = SessionChoices(session(of: selection)?.status)
        for (button, choice) in [(mainButton, choices.main), (changeButton, choices.change), (endButton, choices.end)] {
            button.title = choice.action.title
            button.isEnabled = selection != nil && choice.isEnabled
        }
        reloadButton.isHidden = !store.isExternal
        reloadButton.isEnabled = !store.isFetching && !store.isSaving
        let reason = store.isExternal && store.configuration.overrideWriteCommand == nil
            ? "Set config_override_write_command to change the connections here." : nil
        [addButton, editButton, keysButton, deleteButton].forEach { $0.toolTip = reason }
    }

    /// The file may have been edited by hand meanwhile.
    func windowDidBecomeKey(_ notification: Notification) {
        store.reload()
    }

    // MARK: Actions

    @objc func add() {
        openForm(for: nil)
    }

    @objc private func editSelection() {
        if let selection, selection.isSaved { openForm(for: selection.connection) }
    }

    @objc private func editKeys() {
        guard let window, window.attachedSheet == nil, store.canEdit, let connection = selection?.connection,
              selection?.isSaved == true else { return }
        KeyMapController.edit(connection.keyMap, of: connection.name, on: window) { [weak self] map in
            await self?.store.updateKeyMap(of: connection.name) { stored in
                guard stored == connection.keyMap else {
                    throw KeyMap.Problem(reason: "The keys were changed somewhere else meanwhile. Cancel, and open them again.")
                }
                return map
            }
        }
    }

    private func openForm(for old: Connection?) {
        guard let window, window.attachedSheet == nil, store.canEdit else { return }
        Forms.edit(old, on: window, keepsPassword: store.isExternal) { [weak self] in
            await self?.save($0, replacing: old)
        }
    }

    /// - Returns: what is wrong, or nil.
    private func save(_ connection: Connection, replacing old: Connection?) async -> String? {
        store.reload()
        if store.configuration.connections.contains(where: { $0.name == connection.name && $0.name != old?.name }) {
            return "There is already a connection named \"\(connection.name)\"."
        }
        let session = session(of: rows.first { $0.isSaved && $0.connection.name == old?.name })
        let problem = await store.update { connections in
            if let index = connections.firstIndex(where: { $0.name == old?.name }) {
                var connection = connection
                // The form does not show it, and it may have been changed since.
                connection.keyMap = connections[index].keyMap
                connections[index] = connection
            } else {
                connections.append(connection)
            }
        }
        guard problem == nil else { return problem }
        if let old { forgetPassword(of: old) }
        // With another address the connection is another computer, and the session
        // gets a row of its own.
        if let session, session.connection.keychainAccount == connection.keychainAccount,
           let saved = store.configuration.connections.first(where: { $0.name == connection.name }) { session.adopt(saved) }
        show(renamedTo: connection.name)
        return nil
    }

    @objc private func deleteConnection() {
        guard let window, window.attachedSheet == nil, let row = selection, row.isSaved else { return }
        let selection = row.connection
        let alert = NSAlert()
        alert.messageText = "Delete \(selection.name)?"
        alert.informativeText = "Its password is removed as well."
            + (row.session == nil ? "" : " The open session goes on.")
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await self?.delete(selection) }
        }
    }

    private func delete(_ connection: Connection) async {
        let problem = await store.update { $0.removeAll { $0.name == connection.name } }
        guard let problem else { return forgetPassword(of: connection) }
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "\(connection.name) was not deleted."
        alert.informativeText = problem
        await alert.beginSheetModal(for: window)
    }

    /// Unless another connection goes to the same server.
    private func forgetPassword(of connection: Connection) {
        guard store.problem == nil,
              !store.configuration.connections.contains(where: { $0.keychainAccount == connection.keychainAccount })
        else { return }
        PasswordStore.delete(for: connection)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let connection = rows[row].connection
        let user = connection.username.isEmpty ? "" : "\(connection.username)@"
        let text = switch tableColumn?.identifier.rawValue {
        case "name": connection.name
        case "status": SessionStatus.label(session(of: rows[row])?.status)
        default: "\(connection.protocol.rawValue)://\(user)\(connection.place)"
        }
        let field = NSTextField(labelWithString: text)
        field.toolTip = rows[row].isSaved ? text : "\(text) — open now, but not saved"
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }
}
