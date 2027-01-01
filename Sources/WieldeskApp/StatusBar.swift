import AppKit
import WieldeskCore

/// The line above the remote screen that says where the keyboard goes. In full
/// screen it floats over the remote screen instead.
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
    private lazy var barHeight = heightAnchor.constraint(equalToConstant: 28)

    var isFloating = false {
        didSet {
            layer?.cornerRadius = isFloating ? 8 : 0
            layer?.backgroundColor = isFloating ? NSColor.black.withAlphaComponent(0.8).cgColor : nil
            appearance = isFloating ? NSAppearance(named: .darkAqua) : nil
            barHeight.constant = isFloating ? 34 : 28
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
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
            barHeight,
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// What is under the floating bar belongs to the remote screen, except for
    /// the button.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return isFloating && hit !== button ? nil : hit
    }

    /// Fades a floating bar in or out.
    func setVisible(_ isVisible: Bool) {
        guard isVisible == isHidden || (isVisible && alphaValue < 1) else { return }
        guard isFloating, !isVisible else {
            isHidden = !isVisible
            // Through the animator, or a fade that is still running goes on.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                animator().alphaValue = 1
            }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.5
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.alphaValue == 0 else { return }
                self.isHidden = true
            }
        }
    }

    func show(_ state: CaptureState, name: String, shortcut: KeyShortcut) {
        let permission = CapturePermission.current
        switch state {
        case .captured:
            set("keyboard.fill", .systemGreen, "All keys go to \(name). Press \(shortcut.symbols) to release them.")
        case .releasedByUser:
            set("keyboard", .secondaryLabelColor, "Keys stay on this Mac. Click the remote screen to send them to \(name)."
                + (isFloating ? " ⌃⌘F leaves full screen." : ""))
        case .inactive:
            set("keyboard", .secondaryLabelColor, "Keys stay on this Mac while this window is not active.")
        case .limited(.needsPermission):
            set(
                "exclamationmark.triangle.fill", .systemOrange,
                "Keys are not captured. In \"\(permission.name)\", \(permission.choice).",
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
                "Keys are not captured: macOS refused. Remove Wieldesk from \"\(permission.name)\" and add it again.",
                .tryAgain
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
