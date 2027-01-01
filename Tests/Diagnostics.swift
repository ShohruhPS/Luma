import AppKit
import SwiftUI

@MainActor
enum Diagnostics {
    static func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
    private static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        precondition(status == KERN_SUCCESS)
        return Double(info.phys_footprint) / 1e6
    }
    private static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) +
            Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec)/1e6
    }
    static func run(_ app: LumaApp) async {
        setbuf(stdout, nil)
        guard let g = NSScreen.screens.compactMap({ NotchGeometry($0) }).first else {
            print("A Mac with a hardware notch is required.")
            exit(2)
        }
        print("Cutout",g.cutout,"frame",g.frame,"HUD sources",app.hud.available)
        print("Trackpad connected", SpaceSwipeSource.shared.connected)
        testLogic(g)
        if ProcessInfo.processInfo.environment["LUMA_FOCUS"] == "1" {
            app.sleep()
            await checkFocus(g)
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_RELEASE"] == "1" {
            let generation = app.media.streamGeneration
            let previous = app.panel(for: g)
            for key in ["width", "height", "shelf", "hud"] {
                app.preferences.changed?(key)
                precondition(app.media.streamGeneration == generation)
            }
            precondition(app.panel(for: g) !== previous && previous.inputMonitorCount == 0)
            print("Alignment, File Shelf and HUD kept the media listener. Retired panel detached.")
            app.sleep()
            await checkRelease(g)
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_ENERGY"] == "1" {
            await checkEnergy(app, g)
            NSApp.terminate(nil)
            return
        }
        print("Power callbacks", app.battery.running, "baseline available", app.battery.last != nil)
        precondition(app.battery.running == app.preferences.battery)
        if ProcessInfo.processInfo.environment["LUMA_CAPTURES"] == nil {
            await wait(2.5)
            let start = cpu()
            await wait(5)
            print("Initial MB",footprint(),"CPU %",(cpu()-start)/5*100)
        }
        app.sleep()
        precondition(!app.hud.running && !app.battery.running)
        app.wake()
        await wait(0.3)
        print("After wake",app.hud.available)
        // Dispose the live panel and its last metadata before injecting fixtures.
        // The real player can keep playing throughout the test.
        app.sleep()
        let control = app.panel(for: g)
        let model = control.model
        let original = control.panel.frame
        // Approach without entering the notch to exercise cold host creation.
        control.testPointer = CGPoint(x:original.minX+12, y:original.minY+12)
        control.route()
        precondition(control.panel.contentView is IslandHost)
        print("Panel",original, "flipped", control.panel.contentView!.isFlipped)
        precondition(original == g.frame)
        let inside = CGPoint(x: original.midX, y: original.maxY - 12)
        let outside = CGPoint(x: original.maxX + 10, y: original.maxY - 12)
        control.testPointer = outside
        control.route()
        await wait(0.4)
        model.simulateFeedback = ProcessInfo.processInfo.environment["LUMA_HAPTIC_TEST"] != "1"
        if ProcessInfo.processInfo.environment["LUMA_SPACE_LIVE"] == "1" {
            await checkLiveDesktop(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_EARBUDS"] == "1" {
            await checkEarbudLevels(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_SWITCH"] == "1" {
            await checkSwitches(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_BENCH"] == "1" {
            await benchmark(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_OFF"] == "1" {
            precondition(!app.preferences.shelf && !app.preferences.battery)
            precondition(control.panel.contentView?.registeredDraggedTypes.contains(.fileURL) == false)
            precondition(control.updateDrop(at: .init(x: 220, y: 18)) == [])
            model.power(.init(pluggedIn: true, percent: 82), alert: .connected)
            precondition(!control.receivingFiles && !model.dropping && model.state == .idle)
            precondition(!app.battery.running && model.feedbackLog.isEmpty)
            print("Both features disabled. No file registration, power observer or side effects.")
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_AUDIO_TEST"] == "1" {
            await testOutput()
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_ACTIVITIES"] == "1" {
            await testActivities(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_FEATURES"] == "1" {
            model.update(Track(title: "After the Rain", artist: "Mira Lane", playing: true,
                               duration: 243, elapsed: 81, tint: .systemTeal))
            await wait(0.5)
            await testFeatures(control, inside: inside, outside: outside)
            await testSpaceSwipe(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_SWIPE_ONLY"] == "1" {
            model.update(Track(title: "After the Rain", artist: "Mira Lane", playing: true,
                               duration: 243, elapsed: 81, tint: .systemTeal))
            await wait(0.6)
            await testSpaceSwipe(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        if ProcessInfo.processInfo.environment["LUMA_NEW"] == "1" {
            await checkNew(control)
            app.sleep()
            NSApp.terminate(nil)
            return
        }
        let firstTap = model.feedbackLog.count
        control.testPointer = inside
        control.route()
        await wait(0.55)
        print("Initial fixture", model.state, control.path.boundingRect, "hover",model.inside)
        precondition(model.state == .idle)
        checkSize(control, g.size(.idle, hovering: true))
        print("Idle peek", control.path.boundingRect, "haptics enabled", app.preferences.haptics)
        if app.preferences.haptics { precondition(model.feedbackLog.count == firstTap + 1) }
        click(control)
        precondition(model.state == .open)
        precondition(model.feedbackLog.count == firstTap + (app.preferences.haptics ? 1 : 0))
        model.simulateFeedback = true
        await wait(0.68)
        precondition(model.feedbackLog.count == firstTap + (app.preferences.haptics ? 1 : 0))
        print("Expansion added zero haptics through settling")
        report(control,"empty")
        checkSize(control, g.open)
        control.testPointer = outside
        control.route()
        await wait(0.045)
        precondition(model.state == .open)
        click(control, outside: true)
        precondition(model.state == .idle)
        await wait(0.05)
        checkSize(control, g.open)
        await wait(0.65)
        checkSize(control, g.cutout)
        print("Idle hover, click, outside dismissal and initial fade verified")
        var track = Track(title: "After the Rain", artist: "Mira Lane", playing: true,
                          duration: 243, elapsed: 81, tint: .systemTeal)
        track.cover = artwork()
        if let cover = track.cover { track.tint = StreamDecoder.dominant(cover) }
        model.update(track)
        await wait(0.65)
        report(control, "live")
        let root = control.panel.contentView!.layer!
        let originalBars = barIDs(root)
        precondition(originalBars.count == 4)
        var barSamples = Set<[Int]>()
        for _ in 0..<4 {
            if let layer = control.panel.contentView?.layer { barSamples.insert(barHeights(layer)) }
            await wait(0.11)
        }
        print("Equalizer compositor samples",barSamples)
        let liveStart = cpu()
        await wait(1.5)
        print("Closed with media CPU %", (cpu()-liveStart)/1.5*100, "MB",footprint())
        let rect = control.path.boundingRect
        if !model.inside {
            precondition(abs(rect.width-g.cutout.width-64) < 0.1 && abs(rect.height-g.cutout.height) < 0.1)
        }
        precondition(control.contains(CGPoint(x: rect.minX+16, y: 14)))
        precondition(!control.contains(CGPoint(x: rect.minX-1, y: 14)))
        precondition(!control.contains(CGPoint(x: rect.minX+1, y: rect.height-1)))
        await checkRouting(control)
        control.testPointer = inside
        control.route()
        await wait(0.85)
        precondition(model.state == .live)
        checkSize(control, g.size(.live, hovering: true))
        report(control, "hover")
        // Reverse in flight, re-enter, and click before the new peek has settled.
        for _ in 0..<3 {
            control.testPointer = outside
            control.route()
            await wait(0.07)
            control.testPointer = inside
            control.route()
            await wait(0.06)
        }
        let before = control.path.boundingRect
        click(control)
        precondition(model.state == .open && control.path.boundingRect == before)
        print("Click mid-peek", before)
        let notify = model.onPath
        var frames: [Double] = []
        model.onPath = { path in
            frames.append(CACurrentMediaTime())
            notify?(path)
        }
        var widths = Set<Int>()
        var maximum = CGSize.zero
        var transitionPeak = 0.0
        var sampledMotion = false
        for _ in 0..<42 {
            await wait(0.016)
            let b = control.path.boundingRect
            if !sampledMotion && (70...137).contains(b.height) {
                sampledMotion = true
                report(control, "moving")
            }
            precondition(barIDs(root) == originalBars, "Equalizer was replaced during expansion")
            transitionPeak = max(transitionPeak, footprint())
            widths.insert(Int(b.width*10))
            maximum.width = max(maximum.width, b.width)
            maximum.height = max(maximum.height, b.height)
            precondition(b.minY == 0 && b.height <= 185.01 && b.width <= 340.01)
            precondition(control.panel.frame == original)
        }
        model.onPath = notify
        let intervals = zip(frames, frames.dropFirst()).map { ($1 - $0) * 1000 }.filter { $0 > 2 }.sorted()
        if let longest = intervals.last {
            print("Path intervals ms median", intervals[intervals.count/2], "longest", longest)
        }
        print("Distinct expansion widths",widths.count,"peak",maximum,"MB",transitionPeak)
        precondition(widths.count > 4 && maximum.height > g.open.height)
        checkSize(control, g.open)
        report(control,"open")
        await checkRouting(control)
        control.testPointer = outside
        control.route()
        await wait(0.08)
        control.testPointer = inside
        control.route()
        await wait(0.24)
        precondition(model.state == .open)
        control.testPointer = outside
        control.route()
        await wait(0.4)
        let returning = control.path.boundingRect
        precondition(returning.height > g.cutout.height && returning.height < g.open.height)
        control.testPointer = inside
        control.route()
        click(control)
        await wait(0.65)
        checkSize(control, g.open)
        print("Re-entry during grace and click during retraction passed", returning)
        let skips = model.feedbackLog.count
        track.title = "A title that extends well beyond the available horizontal space"
        track.artist = "An artist whose name needs a very soft fade at the end"
        model.update(track)
        model.skip(next: true)
        await wait(0.10)
        report(control,"stretch")
        precondition(control.path.boundingRect.maxX > original.width / 2 + g.open.width / 2 + 5)
        if app.preferences.haptics { precondition(model.feedbackLog.count == skips + 1) }
        await wait(0.35)
        report(control,"fade")
        control.testPointer = outside
        control.route()
        await wait(0.95)
        precondition(model.state == .live)
        report(control,"closed")
        precondition(barIDs(root) == originalBars)
        print("Same four bars across expand, reversal and collapse")
        if app.preferences.shelf && app.preferences.battery {
            await testFeatures(control, inside: inside, outside: outside)
        }
        await testTuck(control, inside: inside, outside: outside, track: track)
        await testSpaceSwipe(control)
        model.show(.init(kind: .volume, level: 0.65))
        await wait(0.5)
        report(control,"volume")
        let limits = model.feedbackLog.count
        model.show(.init(kind: .brightness, level: 1))
        await wait(0.1)
        report(control,"limit")
        precondition(control.path.boundingRect.width > g.hudWidth + 2)
        await wait(0.4)
        model.show(.init(kind: .volume, level: 0))
        await wait(0.10)
        precondition(control.path.boundingRect.minX < (original.width - g.hudWidth)/2 - 2)
        if app.preferences.haptics {
            precondition(model.feedbackLog.count == limits + 2 && model.feedbackLog.last == .generic)
        }
        if !app.preferences.haptics { precondition(model.feedbackLog.isEmpty) }
        print("Feedback requests",model.feedbackLog.count, "both edge directions passed")
        await wait(1.85)
        precondition(model.state == .live)
        print("Warm MB",footprint())
        let count = Int(ProcessInfo.processInfo.environment["LUMA_CYCLES"] ?? "4") ?? 4
        for cycle in 1...max(count,1) {
            model.pointer(true)
            model.expand()
            await wait(0.48)
            transitionPeak = max(transitionPeak, footprint())
            model.pointer(false)
            await wait(0.72)
            precondition(control.panel.frame == original)
            if cycle % 4 == 0 { print("Cycle", cycle, "MB", footprint()) }
        }
        print("End MB",footprint(), "highest sampled opening MB",transitionPeak)
        model.update(Track())
        await wait(1)
        let restStart = cpu()
        await wait(3)
        print("Rest after stop MB",footprint(),"CPU %",(cpu()-restStart)/3*100)
        app.sleep()
        NSApp.terminate(nil)
    }
    static func checkSize(_ controller: NotchPanelController, _ size: CGSize) {
        let rect = controller.path.boundingRect
        print("Bounds", rect.size, "target", size)
        precondition(abs(rect.width-size.width) < 0.5 && abs(rect.height-size.height) < 0.5)
    }
    static func click(_ control: NotchPanelController, outside: Bool = false) {
        let location = control.panel.convertPoint(fromScreen: control.testPointer ?? NSEvent.mouseLocation)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: location,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: outside ? 0 : control.panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
        let taps = control.model.feedbackLog.count
        if outside { precondition(control.handle(event) != nil) }
        else { NSApp.sendEvent(event) }
        precondition(control.model.feedbackLog.count == taps, "Click added a haptic")
    }
    static func checkRouting(_ control: NotchPanelController) async {
        let saved = control.testPointer
        control.testRoutingOnly = true
        let rect = control.path.boundingRect
        let host = control.panel.contentView!
        let panel = control.panel
        for (x, y, expected) in [(rect.minX+16, 14.0, true), (rect.minX-1, 14.0, false),
                                 (rect.maxX-16, 14.0, true), (rect.maxX+1, 14.0, false),
                                 (rect.midX, rect.maxY+1, false)] {
            let local = CGPoint(x: x, y: y)
            let screenPoint = panel.convertPoint(toScreen: host.convert(local, to: nil))
            control.testPointer = screenPoint
            control.route()
            CATransaction.flush()
            await wait(0.025)
            let hit = host.hitTest(host.convert(local, to: host.superview)) != nil
            precondition(hit == expected && panel.ignoresMouseEvents != expected)
            if (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool == true {
                print("Locked session. Host routing checked, WindowServer check skipped.")
                continue
            }
            let top = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
            let front = top == panel.windowNumber
            if front != expected {
                print("at",screenPoint,"front",top,"Luma",panel.windowNumber, "ignores", panel.ignoresMouseEvents)
                if let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(top)) as? [[String:Any]],
                   let item = list.first {
                    print("Layer", item["kCGWindowLayer"] ?? "?", "Owner",item["kCGWindowOwnerName"] ?? "?")
                }
            }
            print("Expected",expected,"host",hit,"panel accepts",!panel.ignoresMouseEvents,"window server",front)
            precondition(hit == expected && panel.ignoresMouseEvents != expected && front == expected)
        }
        control.testPointer = saved
        control.testRoutingOnly = false
        control.route()
    }
    static func testSpaceSwipe(_ control: NotchPanelController) async {
        let model = control.model
        let original = control.panel.frame
        let count = model.feedbackLog.count
        func hidden() {
            precondition(control.panel.alphaValue == 1 && control.panel.ignoresMouseEvents)
            precondition(model.switchingSpace && model.state == .idle && control.panel.frame == original)
            checkSize(control, model.geometry.cutout)
        }

        // App switching can emit passive Space changes in either order.
        let initialGeneration = model.surfaceGeneration
        let root = control.panel.contentView!.layer!
        let layers = barIDs(root)
        for event in [false, true, true, false] {
            control.workspaceChanged(space: event)
            precondition(!model.switchingSpace && model.state == .live)
        }
        precondition(!TabSwitch.shortcut(48, .command) && !TabSwitch.shortcut(48, .option))
        // Disable input in the first callback and animate the tuck during the slide.
        precondition(model.state == .live)
        let listener = model.onPath
        var shrinking: [CGFloat] = []
        let began = CACurrentMediaTime()
        var elapsed: [Double] = []
        model.onPath = { outline in
            elapsed.append(CACurrentMediaTime() - began)
            shrinking.append(outline.boundingRect.width)
            listener?(outline)
        }
        control.spaceGesture(.began)
        precondition(model.switchingSpace && control.panel.ignoresMouseEvents)
        await wait(0.035)
        report(control, "swipe-start")
        await wait(Motion.tuckDuration)
        hidden()
        model.onPath = listener
        print("Tuck (ms, width)", zip(elapsed, shrinking).map { (Int(($0 * 1000).rounded()), Int($1.rounded())) })
        let extra = shrinking.map { $0 - model.geometry.cutout.width }
        precondition(extra.contains { $0 > 24 && $0 < 63 })
        precondition(extra.contains { $0 > 1 && $0 < 24 })
        precondition(zip(extra, extra.dropFirst()).allSatisfy { $1 <= $0 + 0.1 })
        await wait(0.41)
        hidden()
        precondition(!control.panel.isVisible)
        precondition(barIDs(root).isEmpty && model.surfaceGeneration == initialGeneration)
        report(control, "swipe-held")
        control.workspaceChanged(space: true)
        control.workspaceChanged(space: false)
        await wait(0.23)
        hidden()
        precondition(!control.panel.isVisible)
        control.spaceGesture(.ended)
        await wait(0.06)
        hidden()
        // Reverse before the reveal. A late app event must not tuck permanently.
        control.spaceGesture(.began)
        await wait(0.22)
        hidden()
        precondition(!control.panel.isVisible)
        control.spaceGesture(.ended)
        control.workspaceChanged(space: false)
        await wait(0.05)
        let confirmed = CACurrentMediaTime()
        control.workspaceChanged(space: true)
        await wait(0.06)
        hidden()
        let routePath = model.onPath
        var widths: [CGFloat] = []
        var growthTimes: [Double] = []
        var firstGrowth: Double?
        model.onPath = { path in
            if firstGrowth == nil && path.boundingRect.width > model.geometry.cutout.width + 0.5 {
                firstGrowth = CACurrentMediaTime() - confirmed
            }
            widths.append(path.boundingRect.width)
            growthTimes.append(CACurrentMediaTime())
            routePath?(path)
        }
        await wait(0.035)
        hidden()
        precondition(!control.panel.isVisible)
        await wait(0.24)
        precondition(model.switchingSpace && !control.panel.isVisible)
        await wait(0.22)
        precondition(!model.switchingSpace && model.state == .live)
        // Do not rasterize or compress a screenshot on the main thread
        // halfway through the transition being timed.
        print("Early return width", control.path.boundingRect.width)
        // A second Space confirmation during the spring must not blank the panel.
        control.workspaceChanged(space: true)
        precondition(!model.switchingSpace && model.state == .live)
        await wait(0.32)
        control.workspaceChanged(space: false)
        control.workspaceChanged(space: true)
        await wait(0.09)
        model.onPath = routePath
        precondition((firstGrowth ?? 0) >= Motion.minimumAfterLift - 0.05 + 0.035)
        print("First visible return frame (ms)", Int(((firstGrowth ?? 0) * 1000).rounded()))
        let start = model.geometry.cutout.width
        let target = model.geometry.size(.live, hovering: false).width
        let growing = widths.drop(while: { $0 <= start + 0.5 })
        print("Return widths", growing.map { Int($0.rounded()) })
        precondition(growing.first.map { $0 < target } == true)
        precondition(growing.allSatisfy { $0 > start + 0.5 })
        precondition(growing.drop(while: { $0 < target - 1 }).allSatisfy { $0 > target - 3 })
        let steps = widths.indices.dropFirst().filter { widths[$0-1] > start + 1 && widths[$0-1] < target - 1 }
        let gaps = steps.map { (growthTimes[$0] - growthTimes[$0-1]) * 1000 }
        let mid = steps.filter { ((start + 0.25 * (target-start))...(start + 0.75 * (target-start))).contains(widths[$0-1]) }
        print("Mid-reveal intervals (ms)", mid.map { (growthTimes[$0] - growthTimes[$0-1]) * 1000 })
        precondition(!mid.isEmpty && mid.allSatisfy { widths[$0] > widths[$0-1] + 0.1 })
        print("Reveal maximum frame interval (ms)", gaps.max() ?? 0, "retained equalizer", layers == barIDs(root))
        precondition(steps.count >= 3 && steps.allSatisfy { widths[$0] >= widths[$0-1] - 0.05 })
        precondition(!layers.isEmpty && barIDs(root) == layers)
        precondition(!model.switchingSpace && model.state == .live && control.panel.alphaValue == 1)
        checkSize(control, model.geometry.size(.live, hovering: false))
        report(control, "swipe-landed")

        // A cancelled swipe has no workspace confirmation.
        model.expand()
        await wait(0.08)
        control.spaceGesture(.began)
        precondition(model.switchingSpace && control.panel.ignoresMouseEvents)
        report(control, "swipe-from-open")
        control.spaceGesture(.ended)
        await wait(0.19)
        hidden()
        report(control, "swipe-interrupted-held")
        await wait(0.22)
        hidden()
        precondition(!control.panel.isVisible)
        await wait(Motion.desktopFallback - 0.41 + 0.24)
        precondition(!model.switchingSpace && model.state == .live)
        await wait(0.39)
        precondition(control.panel.alphaValue == 1 && model.state == .live)

        // Playback may pause while the destination slides in.
        let current = model.track
        var paused = current
        paused.playing = false
        control.spaceGesture(.began)
        model.update(paused)
        control.spaceGesture(.ended)
        control.workspaceChanged(space: true)
        await wait(Motion.minimumAfterLift + 0.15)
        precondition(control.panel.alphaValue == 1 && model.state == .idle)
        model.update(current)
        await wait(0.63)
        precondition(model.state == .live && control.panel.frame == original)
        precondition(model.feedbackLog.count == count)
        print("Space swipes passed: animated tuck, held, reversed, single reveal, late events, cancelled, paused, no haptics")
    }

    static func barIDs(_ layer: CALayer) -> [ObjectIdentifier] {
        if layer.animation(forKey: "wave") != nil { return [ObjectIdentifier(layer)] }
        return (layer.sublayers ?? []).flatMap { barIDs($0) }
    }

    static func testTuck(_ control: NotchPanelController, inside: CGPoint, outside: CGPoint, track: Track) async {
        let model = control.model
        let root = control.panel.contentView!.layer!
        let g = model.geometry
        control.switchContext()
        await wait(0.65)
        checkSize(control, g.cutout)
        report(control,"tucked")
        precondition(model.tucked && model.state == .idle && model.track.playing && barIDs(root).isEmpty)
        var packet = track
        packet.elapsed += 1
        packet.playing = false
        model.update(packet)
        model.update(Track())
        model.update(track)
        precondition(model.tucked && model.state == .idle)
        control.testPointer = inside
        control.route()
        await wait(0.53)
        checkSize(control, g.size(.live, hovering: true))
        precondition(!model.tucked && model.state == .live && barIDs(root).count == 4)
        click(control)
        await wait(0.55)
        control.switchContext()
        control.testPointer = outside
        control.route()
        await wait(0.78)
        checkSize(control, g.cutout)
        precondition(model.tucked && model.state == .idle && barIDs(root).isEmpty)
        packet.playing = true
        packet.title = "New track"
        model.update(packet)
        await wait(0.65)
        checkSize(control, g.size(.live, hovering: false))
        precondition(!model.tucked && model.state == .live && barIDs(root).count == 4)
        print("Switch hides both states, suppresses same-track events, returns on hover or new song")
    }

    static func barHeights(_ layer: CALayer) -> [Int] {
        if layer.animation(forKey: "wave") != nil { return [Int(layer.presentation()?.bounds.height ?? 0)] }
        return (layer.sublayers ?? []).flatMap { barHeights($0) }
    }
    static func report(_ control: NotchPanelController, _ state: String) {
        print(state, control.path.boundingRect,"pass-through",control.panel.ignoresMouseEvents,"MB",footprint())
        guard let dir = ProcessInfo.processInfo.environment["LUMA_CAPTURES"],
              let view = control.panel.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir).appendingPathComponent(state+".png"))
    }
    // Same synthetic workload before and after changes. No real playback or pointer events.
    private static func benchmark(_ c: NotchPanelController) async {
        let m = c.model
        var track = Track(title:"Demo", artist:"Test", playing:true, duration:300, cover:artwork())
        m.update(track)
        await wait(0.85)
        let start = cpu()
        await wait(3)
        print("Compact playback CPU %", (cpu()-start)*100/3, "MB",footprint())
        var changes = 0
        let observation = m.objectWillChange.sink { changes += 1 }
        let updates = cpu()
        for i in 1...120 {
            track.elapsed = Double(i)/50
            track.timestamp = Date()
            m.update(track)
            await wait(0.02)
        }
        print("120 timing updates, CPU ms", (cpu()-updates)*1000, "notifications", changes)
        precondition(changes == 0 && m.track.elapsed == 2.4 && m.state == .live)
        let frame = m.geometry.frame
        let moves = cpu()
        for i in 0..<100000 {
            let point = CGPoint(x: frame.minX + CGFloat(i % 480), y: frame.maxY - CGFloat(40 + i % 200))
            precondition(!c.syncHitRegion(at: point))
        }
        print("100k pointer moves below compact player CPU ms", (cpu()-moves)*1000)
        m.expand()
        await wait(0.8)
        let open = cpu()
        await wait(3)
        print("Open player CPU %", (cpu()-open)*100/3, "MB", footprint())
        changes = 0
        let timing = cpu()
        for i in 1...30 {
            track.timestamp = Date()
            track.elapsed = 10 + Double(i)/10
            m.update(track)
            await wait(0.1)
        }
        print("30 open timing updates CPU ms", (cpu()-timing)*1000, "notifications", changes)
        precondition(m.track.elapsed == 13 && m.page == .music && m.state == .open)
        changes = 0
        track.cover = artwork()
        m.update(track)
        precondition(changes > 0)
        observation.cancel()
        let hitStart = cpu()
        var hits = 0
        for i in 0..<100000 {
            if c.contains(CGPoint(x:i%480,y:(i/480)%264)) { hits += 1 }
        }
        print("Hit testing CPU ms", (cpu()-hitStart)*1000, "hits",hits)
        let colors = cpu()
        for _ in 0..<500 { _ = StreamDecoder.dominant(track.cover!) }
        print("500 tints CPU ms", (cpu()-colors)*1000)
        let chunk = Data(repeating:65,count:4096)
        let decoder = StreamDecoder()
        let streamStart = cpu()
        var count = 0
        for _ in 0..<5 {
            autoreleasepool {
                decoder.feed(Data(#"{"payload":{"title":"a","other":""#.utf8)) { _ in preconditionFailure() }
                for _ in 0..<256 { decoder.feed(chunk) { _ in preconditionFailure() } }
                decoder.feed(Data("\"}}\n".utf8)) { _ in count += 1 }
            }
        }
        precondition(count == 5)
        print("5 fragmented 1 MiB packets CPU ms", (cpu()-streamStart)*1000)
    }
    static func artwork() -> CGImage? {
        let c = CGContext(data: nil, width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [NSColor.systemTeal.cgColor, NSColor.systemIndigo.cgColor] as CFArray
        c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors, locations: nil)!,
                             start: .zero, end: CGPoint(x: 110, y: 110), options: [])
        c.setFillColor(NSColor.white.withAlphaComponent(0.75).cgColor)
        c.fillEllipse(in: CGRect(x: 42, y: 48, width: 45, height: 45))
        return c.makeImage()
    }
    static func testLogic(_ g: NotchGeometry) {
        let screen = CGRect(x: -1600, y: 400, width: 1600, height: 1000)
        let inset = CGRect(x:-1600,y:432,width:1600,height:968)
        precondition(FullScreenContext.covers(screen,display:screen,cutout:32,presenting:false))
        precondition(!FullScreenContext.covers(inset,display:screen,cutout:32,presenting:false))
        precondition(FullScreenContext.covers(inset,display:screen,cutout:32,presenting:true))
        // Maximized app below the 33 pt menu bar must not match a 32 pt camera cutout.
        let macBook = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let spotifyZoomed = CGRect(x: 0, y: 33, width: 1470, height: 923)
        precondition(!FullScreenContext.covers(spotifyZoomed, display: macBook, cutout: 32, presenting: true))
        precondition(!FullScreenContext.covers(screen.offsetBy(dx:1600,dy:0),display:screen,cutout:32,presenting:true))
        precondition(!FullScreenContext.covers(screen.insetBy(dx:40,dy:40),display:screen,cutout:32,presenting:true))
        let left = CGRect(x: -1600, y: 1368, width: 710, height: 32)
        let right = CGRect(x: -712, y: 1368, width: 712, height: 32)
        let test = NotchGeometry(id: 1, screen: screen, left: left, right: right, top: 32, scale: 2)!
        precondition(test.frame.midX == -801 && test.frame.maxY == 1400 && test.cutout.width == 178)
        precondition(NotchGeometry(id: 1, screen: screen, left: left, right: right, top: 0, scale: 2) == nil)
        precondition(g.size(.idle, hovering: false) == g.cutout)
        precondition(g.open.height <= 185 && g.open.width <= 340)
        precondition(HUDController.limit(key: 0, volume: 1, light: nil)?.edge == 1)
        precondition(HUDController.limit(key: 3, volume: nil, light: 0)?.edge == -1)
        precondition(HUDController.limit(key: 2, volume: nil, light: 0.5) == nil)
        precondition(TabSwitch.shortcut(48, [.control, .shift]))
        precondition(TabSwitch.shortcut(18, [.command]))
        precondition(!TabSwitch.shortcut(18, [.command], bundle: "com.apple.finder"))
        precondition(!TabSwitch.shortcut(18, []))
        let browser = CGRect(x: 150, y: 120, width: 900, height: 620)
        for bundle in PlaybackSources.telegram + ["unknown.app"] {
            precondition(!TabSwitch.supportsTabs(bundle))
            precondition(!TabSwitch.inStrip(CGPoint(x: 960,y:140), frame:browser,topInset:0,bundle:bundle))
        }
        precondition(TabSwitch.inStrip(CGPoint(x: 380, y: 140), frame: browser, topInset: 0, bundle: "com.google.Chrome"))
        precondition(TabSwitch.inStrip(CGPoint(x: 380, y: 183), frame: browser, topInset: 0, bundle: "com.apple.Safari"))
        precondition(!TabSwitch.inStrip(CGPoint(x: 380, y: 480), frame: browser, topInset: 0, bundle: "com.google.Chrome"))
        for fingers in [3, 4] {
            var detector = SpaceSwipeDetector()
            let start = CGPoint(x: 0.45, y: 0.45)
            precondition(detector.sample(fingers: 2, center: start) == nil)
            precondition(detector.sample(fingers: fingers, center: start) == nil)
            precondition(detector.sample(fingers: fingers, center: .init(x: 0.451, y: 0.45)) == nil)
            precondition(detector.sample(fingers: fingers, center: .init(x: 0.455, y: 0.48)) == nil)
            precondition(detector.sample(fingers: 0, center: .zero) == nil)
            precondition(detector.sample(fingers: fingers, center: start) == nil)
            let x = fingers == 3 ? 0.445 : 0.455
            precondition(detector.sample(fingers: fingers, center: .init(x: x, y: 0.45)) == .began)
            precondition(detector.sample(fingers: fingers, center: start) == nil)
            precondition(detector.sample(fingers: 1, center: start) == .ended)
        }
        var dragDetector = SpaceSwipeDetector()
        precondition(dragDetector.sample(fingers: 3, rawCount: 3, center: .init(x: 0.45, y: 0.45), allowThreeFinger: false) == nil)
        precondition(dragDetector.sample(fingers: 3, rawCount: 3, center: .init(x: 0.40, y: 0.45), allowThreeFinger: false) == nil)
        // A 4-finger swipe with a 1-frame phase dip (raw=4, valid=3) must keep origin and active state.
        precondition(dragDetector.sample(fingers: 4, rawCount: 4, center: .init(x: 0.62, y: 0.45), allowThreeFinger: false) == nil)
        precondition(dragDetector.sample(fingers: 3, rawCount: 4, center: .init(x: 0.57, y: 0.45), allowThreeFinger: false) == nil)
        precondition(dragDetector.sample(fingers: 4, rawCount: 4, center: .init(x: 0.60, y: 0.45), allowThreeFinger: false) == .began)
        precondition(dragDetector.sample(fingers: 3, rawCount: 4, center: .init(x: 0.50, y: 0.45), allowThreeFinger: false) == nil)
        precondition(dragDetector.sample(fingers: 5, rawCount: 5, center: .init(x: 0.5, y: 0.45), allowThreeFinger: false) == nil)
        precondition(dragDetector.sample(fingers: 2, rawCount: 3, center: .init(x: 0.45, y: 0.45), allowThreeFinger: false) == .ended)
        var swipe = Swipe()
        precondition(swipe.add(x: -18, y: 1, phase: .began, time: 0) == nil)
        precondition(swipe.add(x: -18, y: 2, phase: .changed, time: 0.05) == -1)
        precondition(swipe.add(x: -50, y: 1, phase: .changed, time: 0.1) == nil)
        let decoder = StreamDecoder()
        var events: [Track] = []
        let data = Data("""
        {"payload":{"title":"Test","durationMicros":125000000,"elapsedTimeMicros":5000000,"playing":true}}
        {"diff":true,"payload":{"playing":false}}
        {"payload":{}}

        """.utf8)
        for byte in data { decoder.feed(Data([byte])) { events.append($0) } }
        precondition(events.count == 3 && events[1].title == "Test" && !events[1].playing)
        precondition(events[1].elapsed >= 5 && events[1].duration == 125 && events[2].title.isEmpty)
        print("Geometry, media, gestures, and edge checks passed")
    }
}
