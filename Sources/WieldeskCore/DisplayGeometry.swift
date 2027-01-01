import CoreGraphics

/// Where the remote screen is in the view, and which of its pixels is under a
/// point. View coordinates are points from the top left.
public struct DisplayGeometry: Equatable, Sendable {
    public let screen: CGSize
    public let view: CGSize
    /// Pixels of this Mac per point.
    public let backingScale: CGFloat

    /// - Parameter screen: the remote screen in its own pixels.
    public init(screen: CGSize, view: CGSize, backingScale: CGFloat) {
        self.screen = screen
        self.view = view
        self.backingScale = backingScale
    }

    /// Pixels of this Mac per remote pixel.
    private var pixelScale: CGFloat {
        guard screen.width > 0, screen.height > 0 else { return 0 }
        let width = (view.width * backingScale).rounded()
        let height = (view.height * backingScale).rounded()
        // A window has whole points, so on a Retina display it cannot have the
        // odd size of some screens. Less than a point too much is still a match.
        let match = 0..<backingScale
        if match.contains(width - screen.width), match.contains(height - screen.height) { return 1 }
        return min(width / screen.width, height / screen.height)
    }

    /// Whether every remote pixel is one pixel of this Mac, so that nothing may
    /// be interpolated.
    public var isPixelForPixel: Bool { pixelScale == 1 }

    /// Points per remote pixel.
    public var scale: CGFloat { pixelScale / backingScale }

    /// The whole remote screen, as large as it fits, in the middle.
    public var contentRect: CGRect {
        let size = CGSize(width: screen.width * scale, height: screen.height * scale)
        func origin(_ space: CGFloat) -> CGFloat {
            // What is left of a side that fits is a rounding error, and would
            // put the edge of the display outside the remote screen.
            guard space * backingScale >= 1 else { return 0 }
            // Between two pixels everything would be blurred.
            return isPixelForPixel ? (space / 2 * backingScale).rounded(.down) / backingScale : space / 2
        }
        return CGRect(
            x: origin(view.width - size.width),
            y: origin(view.height - size.height),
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
        // An odd number of pixels is no whole number of points on a Retina
        // display, and a window a little too small could not show them all.
        let rule: FloatingPointRoundingRule = factor == 1 ? .up : .toNearestOrAwayFromZero
        return CGSize(width: (points.width * factor).rounded(rule), height: (points.height * factor).rounded(rule))
    }

    /// How much of the top of a window is behind the camera housing of the
    /// display. Coordinates are AppKit's, from the bottom.
    /// - Parameter housing: the height of the housing, 0 without one.
    public static func topInset(windowTop: CGFloat, displayTop: CGFloat, housing: CGFloat) -> CGFloat {
        housing > 0 ? max(0, windowTop - (displayTop - housing)) : 0
    }
}
