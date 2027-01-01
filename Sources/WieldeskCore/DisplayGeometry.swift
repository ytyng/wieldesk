import CoreGraphics

/// Where the remote screen is in the view, and which of its pixels is under a
/// point. View coordinates are points from the top left.
public struct DisplayGeometry: Equatable, Sendable {
    public let screen: CGSize
    public let view: CGSize

    /// - Parameter screen: the remote screen in its own pixels.
    public init(screen: CGSize, view: CGSize) {
        self.screen = screen
        self.view = view
    }

    /// Points per remote pixel.
    public var scale: CGFloat {
        guard screen.width > 0, screen.height > 0 else { return 0 }
        return min(view.width / screen.width, view.height / screen.height)
    }

    /// The whole remote screen, as large as it fits, in the middle.
    public var contentRect: CGRect {
        let size = CGSize(width: screen.width * scale, height: screen.height * scale)
        return CGRect(
            x: (view.width - size.width) / 2,
            y: (view.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// The remote pixel nearest to `point`; points outside the remote screen
    /// give a pixel on its edge, so that a drag can leave the window.
    public func remotePoint(at point: CGPoint) -> RemotePoint? {
        guard scale > 0 else { return nil }
        let rect = contentRect
        func pixel(_ offset: CGFloat, _ count: CGFloat) -> Int {
            Int(min(max((offset / scale).rounded(.down), 0), count - 1))
        }
        return RemotePoint(x: pixel(point.x - rect.minX, screen.width), y: pixel(point.y - rect.minY, screen.height))
    }

    /// A window content size that shows the screen pixel for pixel if it fits
    /// into `available`, and smaller with the same shape otherwise.
    public static func initialSize(screen: CGSize, available: CGSize, backingScale: CGFloat) -> CGSize {
        let points = CGSize(width: screen.width / backingScale, height: screen.height / backingScale)
        let factor = min(1, available.width / points.width, available.height / points.height)
        return CGSize(width: (points.width * factor).rounded(), height: (points.height * factor).rounded())
    }
}
