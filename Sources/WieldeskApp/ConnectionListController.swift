import AppKit
import WieldeskCore

/// The first window: the saved connections.
@MainActor
final class ConnectionListController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let store: ConfigurationStore
    private let onConnect: (Connection) -> Void
    private var connections: [Connection] = []

    private let table = NSTableView()
    private let problem = NSTextField(wrappingLabelWithString: "")
    private let empty = NSTextField(labelWithString: "No connections yet. Add one to begin.")
    private lazy var connectButton = NSButton(title: "Connect", target: self, action: #selector(connect))
    private lazy var addButton = NSButton(title: "Add…", target: self, action: #selector(add))
    private lazy var editButton = NSButton(title: "Edit…", target: self, action: #selector(editSelection))
    private lazy var deleteButton = NSButton(title: "Delete…", target: self, action: #selector(deleteConnection))
    private lazy var reloadButton = NSButton(title: "Reload", target: self, action: #selector(reload))

    init(store: ConfigurationStore, onConnect: @escaping (Connection) -> Void) {
        self.store = store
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
        for (identifier, title, width) in [("name", "Name", 180), ("address", "Address", 280)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = CGFloat(width)
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.target = self
        table.doubleAction = #selector(connect)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        problem.textColor = .systemRed
        problem.isSelectable = true
        empty.textColor = .secondaryLabelColor
        connectButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [addButton, editButton, deleteButton, reloadButton, NSView(), connectButton])
        let stack = NSStackView(views: [problem, scroll, buttons])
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
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        return content
    }

    private func show() {
        let selected = selection?.name
        connections = store.configuration.connections
        problem.stringValue = store.problem ?? ""
        problem.isHidden = store.problem == nil
        table.reloadData()
        let row = connections.firstIndex { $0.name == selected } ?? (connections.isEmpty ? nil : 0)
        if let row { table.selectRowIndexes([row], byExtendingSelection: false) }
        empty.stringValue = store.isFetching
            ? "Reading the connections… 1Password may ask you to approve."
            : "No connections yet. Add one to begin."
        empty.isHidden = !connections.isEmpty || store.problem != nil
        window?.subtitle = store.isSaving ? "Saving…" : ""
        updateButtons()
    }

    @objc func reload() {
        store.reload(fetchesAgain: true)
    }

    private var selection: Connection? {
        connections.indices.contains(table.selectedRow) ? connections[table.selectedRow] : nil
    }

    private func updateButtons() {
        addButton.isEnabled = store.canEdit
        [editButton, deleteButton].forEach { $0.isEnabled = store.canEdit && selection != nil }
        connectButton.isEnabled = selection != nil
        reloadButton.isHidden = !store.isExternal
        reloadButton.isEnabled = !store.isFetching && !store.isSaving
        let reason = store.isExternal && store.configuration.overrideWriteCommand == nil
            ? "Set config_override_write_command to change the connections here." : nil
        [addButton, editButton, deleteButton].forEach { $0.toolTip = reason }
    }

    /// The file may have been edited by hand meanwhile.
    func windowDidBecomeKey(_ notification: Notification) {
        store.reload()
    }

    // MARK: Actions

    @objc private func connect() {
        if let selection { onConnect(selection) }
    }

    @objc func add() {
        openForm(for: nil)
    }

    @objc private func editSelection() {
        if let selection { openForm(for: selection) }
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
        let problem = await store.update { connections in
            if let index = connections.firstIndex(where: { $0.name == old?.name }) {
                connections[index] = connection
            } else {
                connections.append(connection)
            }
        }
        if problem == nil, let old { forgetPassword(of: old) }
        return problem
    }

    @objc private func deleteConnection() {
        guard let window, let selection else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \(selection.name)?"
        alert.informativeText = "Its password is removed as well."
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
        connections.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let connection = connections[row]
        let user = connection.username.isEmpty ? "" : "\(connection.username)@"
        let text = tableColumn?.identifier.rawValue == "name"
            ? connection.name
            : "\(connection.protocol.rawValue)://\(user)\(connection.address)"
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }
}
