import SwiftUI

extension Diagnostics {
    static func checkNew(_ control: NotchPanelController) async {
        let model = control.model
        let frame = control.panel.frame
        let g = model.geometry
        let track = Track(title:"Sample", artist:"Luma", playing:true, duration:256,
                          cover:artwork(), tint:.systemPurple)
        model.update(track)
        await wait(0.6)
        model.expand()
        await wait(0.7)
        report(control,"glow")
        checkSize(control,g.open)
        if model.preferences.glow {
            await checkGlow(control)
        }
        await checkPlayback(control, track: track)
        control.setSuppressed(true)
        control.workspaceChanged(space:true)
        control.spaceGesture(.began)
        control.spaceGesture(.ended)
        model.present(.focus(true))
        await wait(0.55)
        precondition(control.suppressed && model.switchingSpace && !control.panel.isVisible)
        precondition(control.panel.ignoresMouseEvents && !control.contains(CGPoint(x:240,y:10)))
        control.setSuppressed(false)
        await wait(Motion.appSwitchDelay + 0.45)
        precondition(model.state == .live && control.panel.isVisible && control.panel.frame == frame)
        checkSize(control,g.size(.live,hovering:false))
        print("Full screen suppression, no pointer capture and animated return passed")
        let preview = SessionPulse()
        for locked in [true, false] {
            preview.show(locked:locked,on:g)
            await wait(0.70)
            let rep = snapshot(preview.previewView!)
            let size = g.size(.live, hovering:false)
            let scale = CGFloat(rep.pixelsWide) / NotchGeometry.canvas.width
            let mid = rep.pixelsWide / 2
            let edge = mid - Int((size.width / 2 - NotchGeometry.compactEar) * scale)
            let h = Int(size.height * scale)
            precondition(rep.colorAt(x:edge + 4,y:h/2)!.alphaComponent > 0.9)
            precondition(rep.colorAt(x:edge - 4,y:h/2)!.alphaComponent < 0.1)
            precondition(rep.colorAt(x:mid,y:h + 2)!.alphaComponent < 0.1)
            if let dir = ProcessInfo.processInfo.environment["LUMA_CAPTURES"] {
                let file = URL(fileURLWithPath:dir).appendingPathComponent(locked ? "lock.png" : "unlock.png")
                try? rep.representation(using:.png,properties:[:])?.write(to:file)
            }
        }
        await wait(0.85)
        precondition(!preview.active)
        preview.clear()
        let window = NSWindow(contentViewController:NSHostingController(rootView: Welcome {}))
        window.center()
        window.orderFrontRegardless()
        await wait(0.55)
        precondition(window.contentView!.frame.width >= 420)
        if let dir = ProcessInfo.processInfo.environment["LUMA_CAPTURES"],
           let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
            view.cacheDisplay(in:view.bounds,to:rep)
            try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:dir).appendingPathComponent("tour.png"))
        }
        window.orderOut(nil)
        print("Isolated lock, unlock and welcome views rendered")
    }

    private static func snapshot(_ view: NSView) -> NSBitmapImageRep {
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private static func checkPlayback(_ control: NotchPanelController, track: Track) async {
        let model = control.model
        let root = control.panel.contentView!.layer!
        func progress(_ layer: CALayer) -> CALayer? {
            if layer.animation(forKey: "progress") != nil { return layer }
            for child in layer.sublayers ?? [] {
                if let found = progress(child) { return found }
            }
            return nil
        }
        var packet = track
        packet.timestamp = Date()
        packet.elapsed = 120
        packet.rate = 2
        model.update(packet)
        await wait(0.2)
        let fill = progress(root)!
        let animation = fill.animation(forKey:"progress")!
        precondition((67...68).contains(animation.duration))
        let width = fill.presentation()!.bounds.width
        await wait(0.18)
        precondition(fill.presentation()!.bounds.width > width)
        var changes = 0
        let observation = model.objectWillChange.sink { changes += 1 }
        packet.timestamp.addTimeInterval(0.5)
        packet.elapsed += 1
        model.update(packet)
        precondition(changes == 0)
        packet.elapsed = 45
        model.update(packet)
        precondition(changes > 0)
        observation.cancel()
        packet.playing = false
        model.update(packet)
        await wait(0.25)
        precondition(progress(root) == nil)
        precondition(abs(fill.bounds.width / fill.superlayer!.bounds.width - 45 / track.duration) < 0.01)
        model.update(track)
        await wait(0.2)
        precondition(progress(root) != nil)
        print("Composited progress, double speed, timing updates, seek, pause and resume passed")
    }

    private static func checkGlow(_ control: NotchPanelController) async {
        let model = control.model
        let view = control.panel.contentView!
        // Sample the illuminated strip to the left of the album.
        func intensity() -> Int {
            let rep = snapshot(view)
            let scale = CGFloat(rep.pixelsWide) / NotchGeometry.canvas.width
            let color = rep.colorAt(x:Int(99 * scale), y:Int(67 * scale))!
            return Int(color.usingColorSpace(.sRGB)!.blueComponent * 255)
        }
        let initial = intensity()
        precondition(initial > 10)
        let image = snapshot(view)
        let scale = CGFloat(image.pixelsWide) / NotchGeometry.canvas.width
        let cutout = model.geometry.cutout
        let edge = Int(cutout.height * scale)
        let corner = Int((NotchGeometry.canvas.width - cutout.width) * scale / 2)
        for x in corner..<image.pixelsWide / 2 {
            for y in [edge / 2, edge, edge + 1] {
                let color = image.colorAt(x:x, y:y)!.usingColorSpace(.sRGB)!
                precondition(max(color.redComponent, color.greenComponent, color.blueComponent) < 0.01)
            }
        }
        // The light should curve around the camera rather than ending in a
        // horizontal band across the empty space above the album.
        let wing = Int(110 * scale)
        if wing < corner - Int(24 * scale) {
            let row = (wing...corner).map { x in
                Int(image.colorAt(x:x, y:edge)!.usingColorSpace(.sRGB)!.blueComponent * 255)
            }
            print("Glow across camera corner", row.first!, row[row.count / 2], row.last!)
            precondition(row.first! > 10 && row.last! <= 2)
            precondition(zip(row, row.dropFirst()).allSatisfy { abs($1 - $0) <= 6 })
        }
        model.preferences.earphones.simulate([])
        for page in [IslandPage.timer, .earphones] where page != .earphones || model.preferences.headphones {
            model.select(page)
            var samples = [initial]
            for _ in 0..<22 {
                await wait(0.015)
                samples.append(intensity())
            }
            print("Glow", page, samples)
            precondition(model.page == page && samples.last! <= 2)
            precondition(samples.contains { $0 > 2 && $0 < initial - 2 })
            precondition(zip(samples, samples.dropFirst()).allSatisfy { $1 <= $0 + 2 })
            model.select(.music)
            await wait(0.35)
            precondition(abs(intensity() - initial) <= 2)
            checkSize(control,model.geometry.open)
        }
        model.select(.timer)
        await wait(0.055)
        model.select(.music)
        await wait(0.45)
        precondition(abs(intensity() - initial) <= 2)
        model.dismiss()
        // Sample several actual frames while the shell is still full size.
        // A single timer firing near 100 ms can fall between display commits.
        var fadeSamples: [Int] = []
        for _ in 0..<6 {
            await wait(0.014)
            guard abs(control.path.boundingRect.height - model.geometry.open.height) < 0.5 else { break }
            fadeSamples.append(intensity())
        }
        print("Glow before retraction", initial, fadeSamples)
        precondition(fadeSamples.contains { $0 > initial / 3 && $0 < initial - 2 })
        precondition(zip(fadeSamples, fadeSamples.dropFirst()).allSatisfy { $1 <= $0 + 2 })
        report(control, "glow-fading")
        await wait(0.5)
        precondition(intensity() == 0)
        checkSize(control, model.geometry.size(.live, hovering:false))
        model.expand()
        await wait(0.6)
        model.dismiss()
        await wait(0.13)
        model.expand()
        await wait(0.6)
        checkSize(control, model.geometry.open)
        // A retargeted spring can still shift the mask by a fraction of a
        // pixel. Compare the exact color once the outline has come to rest.
        for _ in 0..<15 {
            let size = control.path.boundingRect.size
            if abs(size.width - model.geometry.open.width) < 0.005 &&
               abs(size.height - model.geometry.open.height) < 0.005 { break }
            await wait(0.02)
        }
        let reopened = intensity()
        print("Glow on interrupted reopen", initial, reopened)
        precondition(abs(reopened - initial) <= 2)
    }
}
