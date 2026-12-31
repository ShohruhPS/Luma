import CoreGraphics

/// All positions are local to the fixed canvas. An outward arc takes the
/// artwork around the lower camera corner as it grows. The bars follow it
/// with a small vertical lag and a brief stretch at the middle of the arc.
struct MediaLayout {
    static let coverSize: CGFloat = 54
    static let barsSize: CGFloat = 14
    static let inset = 18 + NotchGeometry.openEar

    let open: CGFloat
    let side: CGFloat
    let radius: CGFloat
    let cover: CGPoint
    let glowCenter: CGPoint
    let bars: CGPoint
    let scaleX: CGFloat
    let scaleY: CGFloat

    init(_ frame: NotchShape, _ geometry: NotchGeometry) {
        let t = min(1.06, max(0, frame.openness))
        let reveal = min(1.04, max(0, frame.mediaPresence))
        let arc = max(0, 4 * t * (1 - t))
        let center = NotchGeometry.canvas.width / 2
        let camera = geometry.cutout
        let wing = geometry.wingCenter
        let rowEdge = geometry.open.width / 2 - Self.inset
        let rowCenter = geometry.open.height - 14 - 38 - 30 - Self.coverSize / 2
        let peek = min(5, max(0, frame.size.height - camera.height -
                              (geometry.open.height - camera.height) * t))
        let y = camera.height / 2 + peek / 2 + (rowCenter - camera.height / 2) * t
        let tuck = (wing - camera.width / 2) * (1 - reveal)
        let left = wing + (rowEdge - Self.coverSize / 2 - wing) * t + 7 * arc
        let right = wing + (rowEdge - Self.barsSize / 2 - wing) * t + 4 * arc - tuck
        open = min(1, t)
        side = (19 + (Self.coverSize - 19) * t) * reveal
        radius = (5 + 7 * t) * reveal
        glowCenter = CGPoint(x: center - left, y: y)
        cover = CGPoint(x: center - left + tuck, y: y)
        bars = CGPoint(x: center + right, y: y - 3 * arc)
        scaleX = reveal * (1 - 0.06 * arc)
        scaleY = reveal * (1 + 0.22 * arc)
    }
}
