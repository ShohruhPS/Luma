import AppKit

struct NotchGeometry: Equatable {
    // Three shadow radii plus the downward offset, even at maximum overshoot.
    static let maximum = CGSize(width: 340, height: 185)
    static let canvas = CGSize(width: 480, height: 264)
    static let openEar: CGFloat = 10
    static let compactEar: CGFloat = 5
    private static let compactWing: CGFloat = 32
    let id: CGDirectDisplayID
    let frame: CGRect
    let cutout: CGSize
    let scale: CGFloat

    init?(_ screen: NSScreen, width: CGFloat = 0, height: CGFloat = 0) {
        guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        self.init(id: id, screen: screen.frame, left: left, right: right,
                  top: screen.safeAreaInsets.top, scale: screen.backingScaleFactor,
                  width: width, height: height)
    }

    init?(id: CGDirectDisplayID, screen: CGRect, left: CGRect, right: CGRect,
          top: CGFloat, scale: CGFloat, width: CGFloat = 0, height: CGFloat = 0) {
        guard top > 0, left.maxX < right.minX, scale > 0 else { return nil }
        self.id = id
        self.scale = scale
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let mid = (left.maxX + right.minX) / 2
        let size = Self.canvas
        frame = CGRect(x: snap(mid - size.width / 2), y: screen.maxY - size.height,
                       width: size.width, height: size.height)
        cutout = CGSize(width: snap(right.minX - left.maxX + min(2, max(-2, width))),
                        height: snap(top + min(2, max(-2, height))))
    }

    var open: CGSize { CGSize(width: 328, height: min(180, max(172, cutout.height + 144))) }
    var wingCenter: CGFloat { (cutout.width + Self.compactWing - Self.compactEar) / 2 }
    var hudWidth: CGFloat { min(300, max(276, cutout.width + 106)) }

    var batteryWidth: CGFloat { min(300, max(hudWidth, cutout.width + 120)) }

    func size(_ state: IslandState, hovering: Bool) -> CGSize {
        switch state {
        case .idle, .live:
            let wings: CGFloat = state == .live ? 2 * Self.compactWing : 0
            return CGSize(width: cutout.width + wings + (hovering ? 12 : 0),
                          height: cutout.height + (hovering ? 5 : 0))
        case .open: return open
        case .notice: return CGSize(width: 306, height:cutout.height + 66)
        case .timer: return CGSize(width:batteryWidth, height:cutout.height)
        case .hud: return CGSize(width: hudWidth, height: cutout.height)
        case .battery: return CGSize(width: batteryWidth, height: cutout.height)
        }
    }
}

enum IslandState { case idle, live, open, hud, battery, notice, timer }
