import CoreGraphics

/// Turns scroll distances into wheel steps, which is all VNC knows.
public struct ScrollAccumulator {
    /// Points of a trackpad per step.
    private static let pointsPerStep: CGFloat = 10
    /// A fast flick must not queue up seconds of scrolling.
    private static let maximumSteps: CGFloat = 20

    private var rest = CGVector.zero

    public init() {}

    /// - Parameter isPrecise: whether the distances are points (a trackpad)
    ///   rather than lines (a mouse wheel).
    public mutating func add(x: CGFloat, y: CGFloat, isPrecise: Bool) -> (x: Int, y: Int) {
        guard isPrecise else { return (Self.lines(x), Self.lines(y)) }
        return (Self.steps(x, &rest.dx), Self.steps(y, &rest.dy))
    }

    private static func lines(_ distance: CGFloat) -> Int {
        // A slow wheel reports a fraction of a line for a whole notch.
        Int(clamped(distance.rounded(.awayFromZero)))
    }

    private static func steps(_ distance: CGFloat, _ rest: inout CGFloat) -> Int {
        if distance * rest < 0 { rest = 0 }
        rest += distance / pointsPerStep
        let whole = rest.rounded(.towardZero)
        rest -= whole
        return Int(clamped(whole))
    }

    private static func clamped(_ steps: CGFloat) -> CGFloat {
        min(max(steps, -maximumSteps), maximumSteps)
    }
}
