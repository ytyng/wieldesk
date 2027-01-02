import CoreGraphics

/// Which display the connection list belongs on while sessions cover displays.
public enum ListPlacement {
    public struct Display: Equatable, Sendable {
        public let frame: CGRect
        /// Without the menu bar and the Dock.
        public let usable: CGRect
        public let isCovered: Bool

        public init(frame: CGRect, usable: CGRect, isCovered: Bool) {
            self.frame = frame
            self.usable = usable
            self.isCovered = isCovered
        }
    }

    /// - Parameter pointer: the display the user is looking at, preferred if it
    ///   is free.
    /// - Returns: the new frame, or nil if the list stays where it is: it can be
    ///   seen there, or there is no better place.
    public static func newFrame(list: CGRect, displays: [Display], pointer: CGPoint) -> CGRect? {
        func overlap(_ display: Display) -> CGFloat {
            let common = display.frame.intersection(list)
            return common.isNull ? 0 : common.width * common.height
        }
        let current = displays.max { overlap($0) < overlap($1) }
        if let current, overlap(current) > 0, !current.isCovered { return nil }
        let free = displays.filter { !$0.isCovered }
        guard let target = free.first(where: { $0.frame.contains(pointer) }) ?? free.first else { return nil }
        let size = CGSize(width: min(list.width, target.usable.width), height: min(list.height, target.usable.height))
        return CGRect(
            x: (target.usable.midX - size.width / 2).rounded(),
            y: (target.usable.midY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }
}
