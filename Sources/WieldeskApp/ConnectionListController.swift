import AppKit
import WieldeskCore

/// The first window: the saved connections.
@MainActor
final class ConnectionListController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let file: ConfigurationFile
    private let onConnect: (Connection) -> Void
    private var connections: [Connection] = []
    private var hasValidFile = true

    private let table = NSTableView()
    private let problem = NSTextField(wrappingLabelWithString: "")
    private let empty = NSTextField(labelWithString: "No connections yet. Add one to begin.")
    private lazy var connectButton = NSButton(title: "Connect", target: self, action: #selector(connect))
    private lazy var addButton = NSButton(title: "Add…", target: self, action: #selector(add))
    private lazy var editButton = NSButton(title: "Edit…", target: self, action: #selector(edit))
    private lazy var deleteButton = NSButton(title: "Delete…", target: self, action: #selector(deleteConnection))

    init(file: ConfigurationFile, onConnect: @escaping (Connection) -> Void) {
        self.file = file
        self.onConnect = onConnect
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = "Wieldesk"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 420, height: 240)
        window.delegate = self
        window.contentView = makeContent()
        window.center()
        reload()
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
        let buttons = NSStackView(views: [addButton, editButton, deleteButton, NSView(), connectButton])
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

    private func reload() {
        let selected = selection?.name
        do {
            connections = try file.load().connections
            hasValidFile = true
            problem.isHidden = true
        } catch {
            connections = []
            hasValidFile = false
            problem.stringValue = error.localizedDescription
            problem.isHidden = false
        }
        table.reloadData()
        let row = connections.firstIndex { $0.name == selected } ?? (connections.isEmpty ? nil : 0)
        if let row { table.selectRowIndexes([row], byExtendingSelection: false) }
        empty.isHidden = !connections.isEmpty || !hasValidFile
        updateButtons()
    }

    private var selection: Connection? {
        connections.indices.contains(table.selectedRow) ? connections[table.selectedRow] : nil
    }

    private func updateButtons() {
        addButton.isEnabled = hasValidFile
        [connectButton, editButton, deleteButton].forEach { $0.isEnabled = selection != nil }
    }

    /// The file may have been edited by hand meanwhile.
    func windowDidBecomeKey(_ notification: Notification) {
        reload()
    }

    // MARK: Actions

    @objc private func connect() {
        if let selection { onConnect(selection) }
    }

    @objc func add() {
        guard let window, window.attachedSheet == nil, hasValidFile else { return }
        Forms.edit(nil, on: window) { [weak self] in self?.save($0, replacing: nil) }
    }

    @objc private func edit() {
        guard let window, let selection else { return }
        Forms.edit(selection, on: window) { [weak self] in self?.save($0, replacing: selection) }
    }

    /// - Returns: what is wrong, or nil.
    private func save(_ connection: Connection, replacing old: Connection?) -> String? {
        do {
            let others = try file.load().connections.filter { $0.name != old?.name }
            if others.contains(where: { $0.name == connection.name }) {
                return "There is already a connection named \"\(connection.name)\"."
            }
            try file.update { configuration in
                if let index = configuration.connections.firstIndex(where: { $0.name == old?.name }) {
                    configuration.connections[index] = connection
                } else {
                    configuration.connections.append(connection)
                }
            }
            if let old { forgetPassword(of: old) }
            reload()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @objc private func deleteConnection() {
        guard let window, let selection else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \(selection.name)?"
        alert.informativeText = "Its password is removed from the Keychain as well."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            do {
                try file.update { $0.connections.removeAll { $0.name == selection.name } }
                forgetPassword(of: selection)
            } catch {
                logger.error("deleting a connection failed")
            }
            reload()
        }
    }

    /// Unless another connection goes to the same server.
    private func forgetPassword(of connection: Connection) {
        guard let saved = try? file.load().connections,
              !saved.contains(where: { $0.keychainAccount == connection.keychainAccount }) else { return }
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
