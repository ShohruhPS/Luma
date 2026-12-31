import SwiftUI

// All coordinates are in the flipped, fixed-size host. The top edge stays at y = 0.
struct NotchShape: Shape {
    var size: CGSize
    var stretch: CGFloat
    var openness: CGFloat
    var mediaPresence: CGFloat = 0
    let hardware: CGSize

    typealias Pair = AnimatablePair<CGFloat, CGFloat>
    var animatableData: AnimatablePair<Pair, AnimatablePair<Pair, CGFloat>> {
        get { .init(.init(size.width, size.height), .init(.init(stretch, openness), mediaPresence)) }
        set {
            size = .init(width: newValue.first.first, height: newValue.first.second)
            stretch = newValue.second.first.first
            openness = newValue.second.first.second
            mediaPresence = newValue.second.second
        }
    }

    func bounds(in rect: CGRect) -> CGRect {
        let width = min(NotchGeometry.maximum.width, max(hardware.width, size.width))
        let height = min(NotchGeometry.maximum.height, max(hardware.height, size.height))
        let extra = min(NotchGeometry.maximum.width - width, abs(stretch))
        return CGRect(x: rect.midX - width / 2 - (stretch < 0 ? extra : 0),
                      y: rect.minY, width: width + extra, height: height)
    }

    func path(in rect: CGRect) -> Path {
        let b = bounds(in: rect)
        // Resolve both radii from the same interpolated measurements as the outline.
        let t = max(0, openness)
        let peek = min(1, max(0, (b.height - hardware.height) / 5)) * max(0, 1 - t)
        let ear = NotchGeometry.compactEar + peek + (NotchGeometry.openEar - NotchGeometry.compactEar) * t
        let r = min(ear, max(0, (b.width - hardware.width) / 2))
        let bottom = min(10 + 2.5 * peek + 19 * t, b.height * 0.48)
        let body = UnevenRoundedRectangle(bottomLeadingRadius: bottom,
                                           bottomTrailingRadius: bottom, style: .continuous)
            .path(in: b.insetBy(dx: r, dy: 0))
        guard r > 0.01 else { return body }
        // Join both concave quarter curves to the continuous body in a single fill.
        var crown = Path()
        crown.move(to: CGPoint(x: b.minX, y: b.minY))
        crown.addLine(to: CGPoint(x: b.maxX, y: b.minY))
        crown.addCurve(to: CGPoint(x: b.maxX-r, y: b.minY+r),
                       control1: CGPoint(x: b.maxX-r*0.62, y: b.minY),
                       control2: CGPoint(x: b.maxX-r, y: b.minY+r*0.38))
        crown.addLine(to: CGPoint(x: b.minX+r, y: b.minY+r))
        crown.addCurve(to: CGPoint(x: b.minX, y: b.minY),
                       control1: CGPoint(x: b.minX+r, y: b.minY+r*0.38),
                       control2: CGPoint(x: b.minX+r*0.62, y: b.minY))
        crown.closeSubpath()
        return body.union(crown)
    }
}
