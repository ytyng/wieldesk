import AppKit
import WieldeskCore

/// Alerts with fields, as sheets.
@MainActor
enum Forms {
    struct CredentialAnswer {
        let credential: RemoteCredential
        let isToBeSaved: Bool
    }

    static func askForCredential(
        on window: NSWindow,
        connection: Connection,
        needsUsername: Bool,
        username: String,
        wantsSaving: Bool,
        message: String?,
        completion: @escaping (CredentialAnswer?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message ?? "Sign in to \(connection.name)"
        alert.informativeText = needsUsername
            ? "Enter the name and password of an account on \(connection.address)."
            : "Enter the password for \(connection.address)."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        let name = NSTextField(string: username)
        let password = NSSecureTextField()
        let save = NSButton(checkboxWithTitle: "Remember in the Keychain", target: nil, action: nil)
        save.state = wantsSaving ? .on : .off
        var rows: [[NSView]] = needsUsername ? [[label("User name:"), name]] : []
        rows += [[label("Password:"), password], [NSGridCell.emptyContentView, save]]
        alert.accessoryView = grid(rows)
        alert.window.initialFirstResponder = needsUsername && username.isEmpty ? name : password
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return completion(nil) }
            completion(CredentialAnswer(
                credential: RemoteCredential(username: needsUsername ? name.stringValue : "", password: password.stringValue),
                isToBeSaved: save.state == .on
            ))
        }
    }

    /// - Parameter submit: returns what is wrong, and the form stays open.
    static func edit(
        _ connection: Connection?,
        on window: NSWindow,
        problem: String? = nil,
        submit: @escaping (Connection) -> String?
    ) {
        let alert = NSAlert()
        alert.messageText = connection == nil || problem != nil ? "Connection" : "Edit \(connection!.name)"
        alert.informativeText = problem ?? "The password is asked for when you connect."
        if problem != nil { alert.alertStyle = .critical }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let name = NSTextField(string: connection?.name ?? "")
        name.placeholderString = "Optional"
        let kind = NSPopUpButton()
        kind.addItems(withTitles: RemoteProtocol.allCases.map(\.displayName))
        let current = connection?.protocol ?? .vnc
        kind.selectItem(at: RemoteProtocol.allCases.firstIndex(of: current) ?? 0)
        let host = NSTextField(string: connection?.host ?? "")
        host.placeholderString = "computer.local"
        let port = NSTextField(string: connection.map { String($0.port) } ?? "")
        port.placeholderString = String(current.defaultPort)
        let username = NSTextField(string: connection?.username ?? "")
        username.placeholderString = "Optional"
        alert.accessoryView = grid([
            [label("Name:"), name], [label("Protocol:"), kind], [label("Host:"), host],
            [label("Port:"), port], [label("User name:"), username]
        ])
        alert.window.initialFirstResponder = host
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            func trimmed(_ field: NSTextField) -> String { field.stringValue.trimmingCharacters(in: .whitespaces) }
            let edited = Connection(
                name: trimmed(name).isEmpty ? trimmed(host) : trimmed(name),
                protocol: RemoteProtocol.allCases[kind.indexOfSelectedItem],
                host: trimmed(host),
                // 0 is refused as a port below.
                port: trimmed(port).isEmpty ? nil : Int(trimmed(port)) ?? 0,
                username: trimmed(username)
            )
            guard let problem = edited.problem ?? submit(edited) else { return }
            // The alert has closed itself; the next one has the same content.
            DispatchQueue.main.async {
                edit(edited, on: window, problem: problem, submit: submit)
            }
        }
    }

    private static func label(_ text: String) -> NSTextField {
        NSTextField(labelWithString: text)
    }

    private static func grid(_ rows: [[NSView]]) -> NSView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        for case let field as NSTextField in rows.compactMap(\.last) {
            field.widthAnchor.constraint(equalToConstant: 200).isActive = true
        }
        grid.setFrameSize(grid.fittingSize)
        return grid
    }
}
