import AppKit
import WieldeskCore

/// The sheet with the key map of a connection.
@MainActor
final class KeyMapController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private var map: KeyMap
    private let save: (KeyMap) async -> String?
    private let sheet = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 380), styleMask: [.titled, .resizable], backing: .buffered, defer: false
    )
    private let table = NSTableView()
    private let problem = NSTextField(wrappingLabelWithString: "")
    private lazy var changeButton = NSButton(title: "Change…", target: self, action: #selector(change))
    private lazy var removeButton = NSButton(title: "Remove", target: self, action: #selector(remove))
    private lazy var saveButton = NSButton(title: "Save", target: self, action: #selector(finish))
    private lazy var cancelButton = NSButton(title: "Cancel", target: self, action: #selector(close))
    /// Keeps itself alive while the sheet is open.
    private static var current: KeyMapController?

    /// - Parameter save: returns what is wrong, and the sheet stays open.
    static func edit(_ map: KeyMap, of name: String, on window: NSWindow, save: @escaping (KeyMap) async -> String?) {
        let controller = KeyMapController(map, name: name, save: save)
        current = controller
        window.beginSheet(controller.sheet) { _ in current = nil }
    }

    private init(_ map: KeyMap, name: String, save: @escaping (KeyMap) async -> String?) {
        self.map = map
        self.save = save
        super.init()
        sheet.contentMinSize = NSSize(width: 420, height: 300)
        sheet.contentView = makeContent(name)
        show()
    }

    private func makeContent(_ name: String) -> NSView {
        for (identifier, title) in [("from", "On this Mac"), ("to", "On the remote computer")] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = 200
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.target = self
        table.doubleAction = #selector(changeClickedRow)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let title = NSTextField(labelWithString: "Keys for \(name)")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingTail
        let help = NSTextField(wrappingLabelWithString: "Keys that are not in the list are sent as they are.")
        help.textColor = .secondaryLabelColor
        problem.textColor = .systemRed
        problem.isSelectable = true
        saveButton.keyEquivalent = "\r"
        cancelButton.keyEquivalent = "\u{1b}"
        let presets = NSPopUpButton(frame: .zero, pullsDown: true)
        presets.addItems(withTitles: ["Preset", "Windows", "No Changes to Any Key"])
        presets.target = self
        presets.action = #selector(choosePreset)
        let add = NSButton(title: "Add…", target: self, action: #selector(add))
        let editing = NSStackView(views: [add, changeButton, removeButton, NSView(), presets])
        let ending = NSStackView(views: [NSView(), cancelButton, saveButton])
        let stack = NSStackView(views: [title, help, scroll, editing, problem, ending])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for view in [title, help, scroll, editing, problem, ending] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        return stack
    }

    private func show(_ text: String? = nil) {
        table.reloadData()
        problem.stringValue = text ?? ""
        problem.isHidden = text == nil
        updateButtons()
    }

    private func updateButtons() {
        [changeButton, removeButton].forEach { $0.isEnabled = map.entries.indices.contains(table.selectedRow) }
    }

    @objc private func add() { openEntry(nil) }

    @objc private func change() {
        if map.entries.indices.contains(table.selectedRow) { openEntry(map.entries[table.selectedRow]) }
    }

    @objc private func changeClickedRow() {
        if table.clickedRow >= 0 { change() }
    }

    private func openEntry(_ old: KeyMap.Entry?) {
        KeyEntryForm.edit(from: old?.from, to: old?.to, on: sheet) { [weak self] entry in
            guard let self else { return }
            if let old, old.from != entry.from { try? map.remove(from: old.from) }
            map.set(entry)
            show()
        }
    }

    @objc private func remove() {
        guard map.entries.indices.contains(table.selectedRow) else { return }
        try? map.remove(from: map.entries[table.selectedRow].from)
        show()
    }

    @objc private func choosePreset(_ sender: NSPopUpButton) {
        map = sender.indexOfSelectedItem == 1 ? KeyMap.preset("windows") ?? map : KeyMap()
        show()
    }

    @objc private func finish() {
        setBusy(true)
        Task {
            let text = await save(map)
            setBusy(false)
            if let text { show(text) } else { close() }
        }
    }

    private func setBusy(_ isBusy: Bool) {
        [saveButton, cancelButton].forEach { $0.isEnabled = !isBusy }
        saveButton.title = isBusy ? "Saving…" : "Save"
    }

    @objc private func close() {
        sheet.sheetParent?.endSheet(sheet)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { map.entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = map.entries[row]
        return NSTextField(labelWithString: tableColumn?.identifier.rawValue == "from" ? entry.from : entry.to)
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
}

/// Two names, which can be typed, chosen, or recorded by pressing the key.
@MainActor
private final class KeyEntryForm: NSObject {
    private let from = NSComboBox()
    private let to = NSComboBox()
    private lazy var recordFrom = NSButton(title: "Press Key", target: self, action: #selector(record))
    private lazy var recordTo = NSButton(title: "Press Key", target: self, action: #selector(record))
    private var recording: NSComboBox?
    private var recorder = KeyRecorder()
    private var monitor: Any?

    /// - Parameter done: gets a valid entry. Until then the form opens again.
    static func edit(
        from: String?, to: String?, problem: String? = nil, on window: NSWindow, done: @escaping (KeyMap.Entry) -> Void
    ) {
        let form = KeyEntryForm()
        let alert = NSAlert()
        alert.messageText = "Key"
        alert.informativeText = problem ?? "Type a name or a combination such as command+tab, choose a name, or press the key."
        if problem != nil { alert.alertStyle = .critical }
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = form.makeContent(from: from ?? "", to: to ?? "")
        alert.window.initialFirstResponder = form.from
        alert.beginSheetModal(for: window) { response in
            form.stop()
            guard response == .alertFirstButtonReturn else { return }
            let (from, to) = (form.from.stringValue, form.to.stringValue)
            do {
                done(try KeyMap.Entry(from: from, to: to))
            } catch {
                // After this alert has closed itself.
                runModally { edit(from: from, to: to, problem: error.localizedDescription, on: window, done: done) }
            }
        }
    }

    private func makeContent(from: String, to: String) -> NSView {
        for (box, text, names) in [(self.from, from, KeyMap.sourceNames), (self.to, to, KeyMap.targetNames)] {
            box.addItems(withObjectValues: names)
            box.stringValue = text
            box.completes = true
            box.numberOfVisibleItems = 14
            box.widthAnchor.constraint(equalToConstant: 190).isActive = true
        }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "On this Mac:"), self.from, recordFrom],
            [NSTextField(labelWithString: "Remote:"), self.to, recordTo]
        ])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.setFrameSize(grid.fittingSize)
        return grid
    }

    @objc private func record(_ sender: NSButton) {
        let box = sender === recordFrom ? from : to
        let isStopping = recording === box
        stop()
        guard !isStopping else { return }
        recording = box
        recorder = KeyRecorder()
        sender.title = "Press it…"
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated { self?.take(event) }
            return nil
        }
    }

    private func take(_ event: NSEvent) {
        let flags = event.modifierFlags.rawValue
        let name: String?
        if event.type == .flagsChanged {
            name = recorder.modifier(keyCode: event.keyCode, flags: flags)
        } else {
            let type = UInt32(truncatingIfNeeded: event.cgEvent?.getIntegerValueField(.keyboardEventKeyboardType) ?? 0)
            let text = KeyboardLayout.current()?.text(keyCode: event.keyCode, isShifted: false, keyboardType: type)
            name = recorder.key(RemoteKey(keyCode: event.keyCode, text: text), flags: flags)
        }
        guard let name else { return }
        // The remote side has the PC's names.
        let isRemote = recording === to
        recording?.stringValue = isRemote ? (try? KeyMap.Entry(from: "tab", to: name).to) ?? name : name
        stop()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        [recordFrom, recordTo].forEach { $0.title = "Press Key" }
    }
}
