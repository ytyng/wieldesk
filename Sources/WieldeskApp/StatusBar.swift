import AppKit
import WieldeskCore

/// The line above the remote screen that says where the keyboard goes.
@MainActor
final class StatusBar: NSView {
    enum Action {
        case allow
        case tryAgain

        var title: String {
            switch self {
            case .allow: "Allow…"
            case .tryAgain: "Try Again"
            }
        }
    }

    var onAction: ((Action) -> Void)?
    private let icon = NSImageView()
    private let text = NSTextField(labelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private var action: Action?

    override init(frame: NSRect) {
        super.init(frame: frame)
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text.lineBreakMode = .byTruncatingTail
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.controlSize = .small
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(press)
        let stack = NSStackView(views: [icon, text, button])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ state: CaptureState, name: String, shortcut: KeyShortcut) {
        switch state {
        case .captured:
            set("keyboard.fill", .systemGreen, "All keys go to \(name). Press \(shortcut.symbols) to release them.")
        case .releasedByUser:
            set("keyboard", .secondaryLabelColor, "Keys stay on this Mac. Click the remote screen to send them to \(name).")
        case .inactive:
            set("keyboard", .secondaryLabelColor, "Keys stay on this Mac while this window is not active.")
        case .limited(.needsPermission):
            set(
                "exclamationmark.triangle.fill", .systemOrange,
                "Keys are not captured: this Mac reacts to shortcuts too. Wieldesk needs the Accessibility permission.",
                .allow
            )
        case .limited(.secureInput):
            set(
                "exclamationmark.triangle.fill", .systemOrange,
                "Keys are not captured: another app has turned on secure input, usually for a password field."
            )
        case .limited(.tapFailed):
            set(
                "exclamationmark.triangle.fill", .systemOrange,
                "Keys are not captured: macOS refused. Turn Wieldesk off and on under Accessibility.", .tryAgain
            )
        }
    }

    func showNote(_ note: String) {
        set("info.circle", .secondaryLabelColor, note)
    }

    private func set(_ symbol: String, _ color: NSColor, _ message: String, _ action: Action? = nil) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = color
        text.stringValue = message
        text.toolTip = message
        self.action = action
        button.title = action?.title ?? ""
        button.isHidden = action == nil
    }

    @objc private func press() {
        if let action { onAction?(action) }
    }
}
