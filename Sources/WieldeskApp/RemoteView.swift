import AppKit
import Metal
import MetalPerformanceShaders
import QuartzCore
import WieldeskCore

/// Shows the remote screen, scaled to fit, and reports the mouse and (where no
/// tap takes them first) the keys.
@MainActor
final class RemoteView: NSView {
    var onPointer: ((RemotePointerEvent) -> Void)?
    /// Returns false if the event is not for the session.
    var onKey: ((NSEvent) -> Bool)?
    /// The user clicked the remote screen.
    var onClick: (() -> Void)?

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var commandQueue = device?.makeCommandQueue()
    private lazy var scaler = device.flatMap { MPSSupportsMTLDevice($0) ? MPSImageLanczosScale(device: $0) : nil }
    private let screenLayer = CAMetalLayer()
    private var texture: MTLTexture?
    private var framebuffer: RemoteFramebuffer?
    private var renderTimer: CADisplayLink?
    private var needsRender = false
    private let pending = PendingUpdates()

    private var scroll = ScrollAccumulator()
    private var heldButtons: [RemoteMouseButton] = []
    private var lastPosition = RemotePoint(x: 0, y: 0)
    private var remoteCursor: RemoteCursor?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        screenLayer.device = device
        screenLayer.pixelFormat = .bgra8Unorm
        // The scaler writes into the drawable with a compute shader.
        screenLayer.framebufferOnly = false
        screenLayer.isOpaque = true
        screenLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer?.addSublayer(screenLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var geometry: DisplayGeometry {
        DisplayGeometry(
            screen: CGSize(width: framebuffer?.width ?? 0, height: framebuffer?.height ?? 0),
            view: bounds.size,
            backingScale: window?.backingScaleFactor ?? 1
        )
    }

    // MARK: Drawing

    func show(_ framebuffer: RemoteFramebuffer) {
        self.framebuffer = framebuffer
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: max(framebuffer.width, 1),
            height: max(framebuffer.height, 1),
            mipmapped: false
        )
        texture = device?.makeTexture(descriptor: descriptor)
        pending.start(framebuffer)
        placeScreen()
    }

    /// Any thread: remembers the change until the next frame.
    nonisolated func update(_ rect: CGRect, of framebuffer: RemoteFramebuffer) {
        pending.add(rect, of: framebuffer)
    }

    override func layout() {
        super.layout()
        placeScreen()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        placeScreen()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        renderTimer?.invalidate()
        renderTimer = nil
        guard window != nil else { return }
        // Fires with the refresh of the display the view is on.
        renderTimer = displayLink(target: self, selector: #selector(renderIfNeeded))
        renderTimer?.add(to: .main, forMode: .common)
    }

    private func placeScreen() {
        let rect = geometry.contentRect
        let backing = window?.backingScaleFactor ?? 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screenLayer.frame = rect
        screenLayer.contentsScale = backing
        screenLayer.magnificationFilter = geometry.isPixelForPixel ? .nearest : .linear
        screenLayer.minificationFilter = geometry.isPixelForPixel ? .nearest : .linear
        CATransaction.commit()
        if let framebuffer, rect.width >= 1, rect.height >= 1 {
            screenLayer.drawableSize = scaler == nil
                ? CGSize(width: framebuffer.width, height: framebuffer.height)
                : CGSize(width: (rect.width * backing).rounded(), height: (rect.height * backing).rounded())
        }
        needsRender = true
        window?.invalidateCursorRects(for: self)
    }

    @objc private func renderIfNeeded() {
        guard let framebuffer, let texture, geometry.scale > 0 else { return }
        if let rect = pending.take(of: framebuffer) {
            let region = rect.intersection(CGRect(x: 0, y: 0, width: texture.width, height: texture.height))
            if !region.isEmpty {
                copy(region, from: framebuffer, to: texture)
                needsRender = true
            }
        }
        guard needsRender, let drawable = screenLayer.nextDrawable(),
              let buffer = commandQueue?.makeCommandBuffer() else { return }
        needsRender = false
        if let scaler, drawable.texture.width != texture.width || drawable.texture.height != texture.height {
            scaler.encode(commandBuffer: buffer, sourceTexture: texture, destinationTexture: drawable.texture)
        } else if let blit = buffer.makeBlitCommandEncoder() {
            blit.copy(from: texture, to: drawable.texture)
            blit.endEncoding()
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private func copy(_ rect: CGRect, from framebuffer: RemoteFramebuffer, to texture: MTLTexture) {
        let region = MTLRegionMake2D(Int(rect.minX), Int(rect.minY), Int(rect.width), Int(rect.height))
        framebuffer.read { base, bytesPerRow in
            texture.replace(
                region: region,
                mipmapLevel: 0,
                withBytes: base + region.origin.y * bytesPerRow + region.origin.x * 4,
                bytesPerRow: bytesPerRow
            )
        }
    }

    // MARK: Cursor

    func showCursor(_ cursor: RemoteCursor?) {
        remoteCursor = cursor
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        guard framebuffer != nil else { return }
        addCursorRect(geometry.contentRect.intersection(bounds), cursor: cursor)
    }

    /// The remote cursor at the size it has on the scaled screen.
    private var cursor: NSCursor {
        guard let remoteCursor else { return .arrow }
        let scale = geometry.scale
        let image = remoteCursor.image
        let size = NSSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        guard size.width >= 1, size.height >= 1 else { return .arrow }
        return NSCursor(
            image: NSImage(cgImage: image, size: size),
            hotSpot: NSPoint(x: remoteCursor.hotSpot.x * scale, y: remoteCursor.hotSpot.y * scale)
        )
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
            owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) { send(.move, event) }
    /// A fast pointer skips the last pixels, and the remote menu bar, Dock and
    /// hot corners wait for it at the very edge.
    override func mouseExited(with event: NSEvent) { send(.move, event) }
    override func mouseDragged(with event: NSEvent) { send(.move, event) }
    override func rightMouseDragged(with event: NSEvent) { send(.move, event) }
    override func otherMouseDragged(with event: NSEvent) { send(.move, event) }

    override func mouseDown(with event: NSEvent) { press(.left, event) }
    override func rightMouseDown(with event: NSEvent) { press(.right, event) }
    override func otherMouseDown(with event: NSEvent) {
        // The side buttons have no place in the protocol.
        if event.buttonNumber == 2 { press(.middle, event) }
    }

    override func mouseUp(with event: NSEvent) { release(.left, event) }
    override func rightMouseUp(with event: NSEvent) { release(.right, event) }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { release(.middle, event) }
    }

    override func scrollWheel(with event: NSEvent) {
        let steps = scroll.add(
            x: event.scrollingDeltaX, y: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas
        )
        guard steps != (0, 0) else { return }
        send(.scroll(x: steps.x, y: steps.y), event)
    }

    private func press(_ button: RemoteMouseButton, _ event: NSEvent) {
        window?.makeFirstResponder(self)
        onClick?()
        guard geometry.contentRect.contains(convert(event.locationInWindow, from: nil)) else { return }
        heldButtons.append(button)
        send(.down(button), event)
    }

    private func release(_ button: RemoteMouseButton, _ event: NSEvent) {
        guard heldButtons.contains(button) else { return }
        heldButtons.removeAll { $0 == button }
        send(.up(button), event)
    }

    /// For when the window loses the mouse in the middle of a drag.
    func releaseButtons() {
        for button in heldButtons {
            onPointer?(RemotePointerEvent(action: .up(button), position: lastPosition))
        }
        heldButtons = []
    }

    private func send(_ action: RemotePointerEvent.Action, _ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // Beside the remote screen the pointer follows along its edge, but only
        // a drag may do more there.
        guard !heldButtons.isEmpty || action.isUp || action == .move || geometry.contentRect.contains(point),
              let position = geometry.remotePoint(at: point) else { return }
        lastPosition = position
        onPointer?(RemotePointerEvent(action: action, position: position))
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) { _ = onKey?(event) }
    override func keyUp(with event: NSEvent) { _ = onKey?(event) }
    override func flagsChanged(with event: NSEvent) { _ = onKey?(event) }

    /// Comes before the menus, so that ⌘C is the remote computer's even where
    /// the keyboard cannot be captured.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self else { return false }
        return onKey?(event) ?? false
    }
}

private extension RemotePointerEvent.Action {
    var isUp: Bool {
        if case .up = self { return true }
        return false
    }
}

/// The changed part of the remote screen since the last frame.
private final class PendingUpdates: @unchecked Sendable {
    private let lock = NSLock()
    private var rect = CGRect.null
    private weak var framebuffer: RemoteFramebuffer?

    /// Everything in `framebuffer` is new.
    func start(_ framebuffer: RemoteFramebuffer) {
        lock.withLock {
            self.framebuffer = framebuffer
            rect = CGRect(x: 0, y: 0, width: framebuffer.width, height: framebuffer.height)
        }
    }

    func add(_ rect: CGRect, of framebuffer: RemoteFramebuffer) {
        lock.withLock {
            guard self.framebuffer === framebuffer else { return }
            self.rect = self.rect.union(rect)
        }
    }

    func take(of framebuffer: RemoteFramebuffer) -> CGRect? {
        lock.withLock {
            guard self.framebuffer === framebuffer, !rect.isNull else { return nil }
            defer { rect = .null }
            return rect
        }
    }
}
