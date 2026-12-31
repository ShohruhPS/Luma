import SwiftUI

extension Diagnostics {
    // Integration test for a real display transition. Start a full-screen
    // transition in another window after the readiness message. Inject the
    // earliest possible arrival, then measure the rendered outline.
    static func checkLiveDesktop(_ control: NotchPanelController) async {
        let model = control.model
        let animation = SpaceAnimation(model.geometry.id)
        model.update(Track(title: "Space check", playing: true, duration: 180, cover: artwork()))
        await wait(0.6)
        let listener = model.onPath
        defer { model.onPath = listener }
        let start = CACurrentMediaTime()
        print("Ready for a desktop transition")
        while !animation.inProgress() {
            if CACurrentMediaTime() - start > 55 { print("No desktop transition observed"); exit(2) }
            await wait(0.015)
        }
        let began = CACurrentMediaTime()
        control.spaceGesture(.began)
        control.spaceGesture(.ended)
        control.workspaceChanged(space: true)
        var widths: [CGFloat] = []
        var first: Double?
        var tucked = false
        var overlap = false
        model.onPath = { path in
            listener?(path)
            let width = path.boundingRect.width
            if width <= model.geometry.cutout.width + 0.5 { tucked = true; return }
            if tucked && control.panel.isVisible {
                if first == nil { first = CACurrentMediaTime() - began }
                if animation.inProgress() { overlap = true }
                widths.append(width)
            }
        }
        while animation.inProgress() && CACurrentMediaTime() - began < 3 { await wait(0.01) }
        let ended = CACurrentMediaTime() - began
        await wait(0.95)
        print("Observed desktop motion ms", Int(ended * 1000), "first growth ms",
              Int((first ?? 0) * 1000), "overlap", overlap, "widths", widths.map { Int($0.rounded()) })
        precondition(tucked && !overlap && first != nil && widths.count >= 3)
        precondition(zip(widths, widths.dropFirst()).allSatisfy { $1 >= $0 - 0.01 })
        precondition(!model.switchingSpace && model.state == .live)
        checkSize(control, model.geometry.size(.live, hovering: false))
    }

    static func checkSwitches(_ control: NotchPanelController) async {
        let model = control.model
        let panel = control.panel
        let frame = panel.frame
        let taps = model.feedbackLog.count
        let cutout = model.geometry.cutout.width
        let live = model.geometry.size(.live, hovering: false).width
        model.update(Track(title: "Switch", playing: true, duration: 200, cover: artwork()))
        await wait(0.6)
        precondition(model.state == .live && panel.isVisible)
        let monitors = control.inputMonitorCount
        let listener = model.onPath
        var widths = [CGFloat]()
        model.onPath = { path in
            listener?(path)
            precondition(panel.frame == frame)
            if panel.isVisible { widths.append(path.boundingRect.width) }
        }
        defer { model.onPath = listener }
        func check(_ label: String, _ values: [CGFloat], growing: Bool) {
            print(label, values.map { Int($0.rounded()) })
            let intermediate = values.filter { $0 > cutout + 0.5 && $0 < live - 0.5 }
            precondition(intermediate.count >= 3)
            precondition(zip(values, values.dropFirst()).allSatisfy { a, b in
                growing ? b >= a - 0.01 : b <= a + 0.01
            })
            precondition(abs(values.last! - (growing ? live : cutout)) < 0.5)
        }
        func selectApp() { control.applicationActivated(keyboardAge: 0.828, clickAge: 10.8) }
        func restored() {
            precondition(model.state == .live && panel.isVisible && !model.switchingSpace)
            precondition(panel.ignoresMouseEvents && control.inputMonitorCount == monitors)
            precondition(model.feedbackLog.count == taps && panel.frame == frame)
            checkSize(control, model.geometry.size(.live, hovering: false))
        }

        // Clicks, passive Space events and a programmatic activation after idle.
        control.applicationActivated(keyboardAge: 0.08, clickAge: 0.01)
        control.workspaceChanged(space: true)
        control.applicationActivated(keyboardAge: 2, clickAge: 5)
        restored()
        // Measured on this Mac when Command-Tab selects Spotify on a
        // different desktop. Activation leads the Space event by ~300 ms.
        control.applicationActivated(keyboardAge: 0.816, clickAge: 6.816)
        precondition(model.switchingSpace && panel.ignoresMouseEvents)
        await wait(0.115)
        precondition(panel.isVisible && control.path.boundingRect.width > cutout + 4)
        await wait(0.15)
        precondition(model.switchingSpace && !panel.isVisible)
        await wait(0.03)
        control.applicationActivated(keyboardAge: 0.611, clickAge: 7.111)
        control.workspaceChanged(space: true)
        await wait(0.08)
        precondition(model.switchingSpace && !panel.isVisible)
        // Repeated Space notifications and a late app activation each
        // invalidate the previous deadline, without restarting the tuck.
        control.workspaceChanged(space: true)
        await wait(0.08)
        precondition(model.switchingSpace && !panel.isVisible)
        control.workspaceChanged(space: false)
        await wait(0.08)
        precondition(model.switchingSpace && !panel.isVisible)
        check("Keyboard tuck", widths, growing: false)
        widths.removeAll()
        await wait(Motion.desktopQuiet + 0.45)
        check("Keyboard reveal", widths, growing: true)
        restored()

        // Finger lift to Space notification, in ms, from slow and fast swipes.
        // Every case must stay off screen until arrival and then reveal once.
        let delays = [771, 561, 592, 991, 567, 932, 573, 533, 536, 522, 559, 493]
        var arrivals = [Int]()
        for ms in delays {
            control.spaceGesture(.began)
            control.spaceGesture(.ended)
            await wait(Double(ms) / 1000)
            precondition(model.switchingSpace && !panel.isVisible)
            widths.removeAll()
            var first: Double?
            let start = CACurrentMediaTime()
            let capture = model.onPath
            model.onPath = { path in
                if first == nil && panel.isVisible && path.boundingRect.width > cutout + 0.5 {
                    first = CACurrentMediaTime() - start
                }
                capture?(path)
            }
            control.workspaceChanged(space: true)
            await wait(Motion.desktopQuiet + 0.45)
            model.onPath = capture
            precondition(first != nil && first! >= Motion.desktopQuiet && first! < Motion.desktopQuiet + 0.25)
            arrivals.append(Int((first! * 1000).rounded()))
            precondition(zip(widths, widths.dropFirst()).allSatisfy { $1 >= $0 - 0.01 })
            restored()
        }
        print("Swipe replays", delays, "first visible growth after arrival (ms)", arrivals)

        widths.removeAll()
        control.setSuppressed(true)
        precondition(panel.isVisible && panel.ignoresMouseEvents && control.inputMonitorCount == 0)
        await wait(0.35)
        precondition(!panel.isVisible && control.suppressed)
        check("Full-screen tuck", widths, growing: false)
        widths.removeAll()
        model.update(Track(title: "New track", playing: true))
        control.setSuppressed(false)
        await wait(0.24)
        precondition(!panel.isVisible && model.switchingSpace)
        await wait(0.56)
        check("Full-screen reveal", widths, growing: true)
        restored()
        precondition(model.track.title == "New track")

        // A second, deliberate switch partway through the first reveal wins.
        // A stale keystroke from before returning must not trigger a double-tuck.
        control.applicationActivated(keyboardAge: 0.828, clickAge: 10.8)
        precondition(!model.switchingSpace)
        control.applicationActivated(keyboardAge: 0.05, clickAge: 10.8)
        for _ in 0..<50 where model.switchingSpace { await wait(0.02) }
        await wait(0.04)
        precondition(model.state == .live && control.path.boundingRect.width < live)
        control.applicationActivated(keyboardAge: 0.828, clickAge: 10.8)
        precondition(!model.switchingSpace)
        control.applicationActivated(keyboardAge: 0.05, clickAge: 10.8)
        precondition(model.switchingSpace)
        await wait(0.265)
        checkSize(control, model.geometry.cutout)
        await wait(0.8)
        restored()

        // An activation mid-swipe must not downgrade .waitingForSpace (1.3 s) to .application (0.38 s).
        control.spaceGesture(.began)
        control.spaceGesture(.ended)
        control.applicationActivated(keyboardAge: 0.05, clickAge: 10.8)
        await wait(0.55)
        precondition(model.switchingSpace && !panel.isVisible)
        control.workspaceChanged(space: true)
        await wait(Motion.desktopQuiet + 0.45)
        restored()

        // Interrupted expansion defers surface reset until hidden (never races orderOut).
        let genBefore = model.surfaceGeneration
        model.expand()
        await wait(0.08)
        control.spaceGesture(.began)
        precondition(model.switchingSpace && model.surfaceGeneration == genBefore)
        control.spaceGesture(.ended)
        control.workspaceChanged(space: true)
        await wait(Motion.minimumAfterLift + 0.38)
        precondition(model.surfaceGeneration == genBefore + 1)
        restored()

        // Timer-only Space swipes must keep swipe input active after finger-up.
        model.update(Track(title: "", playing: false))
        model.preferences.timer.minutes = 5
        model.preferences.timer.start()
        await wait(0.35)
        control.spaceGesture(.began)
        control.spaceGesture(.ended)
        precondition(model.switchingSpace && control.needsSwipeInput)
        control.workspaceChanged(space: true)
        await wait(Motion.minimumAfterLift + 0.38)
        precondition(!model.switchingSpace && model.state == .timer)
        model.preferences.timer.cancel()
        model.update(Track(title: "New track", playing: true))
        await wait(0.6)
        restored()

        // Full-screen reversals still wait for the destination to settle.
        control.setSuppressed(true)
        await wait(0.055)
        control.setSuppressed(false)
        await wait(0.23)
        precondition(model.switchingSpace && !panel.isVisible)
        await wait(Motion.appSwitchDelay + 0.45)
        restored()

        // The destination can change while an older visibility check is pending.
        // The older result must never reveal the notch over the next desktop.
        control.spaceGesture(.began)
        control.spaceGesture(.ended)
        control.workspaceChanged(space: true)
        let firstCheck = Task<Void, Never> { await wait(0.33) }
        control.displayCheckStarted(firstCheck)
        await wait(Motion.desktopQuiet + 0.04)
        precondition(model.switchingSpace && !panel.isVisible)
        let secondCheck = Task<Void, Never> { await wait(0.38) }
        control.displayCheckStarted(secondCheck)
        await wait(0.29)
        precondition(model.switchingSpace && !panel.isVisible)
        await wait(0.48)
        restored()
        print("Superseded destination check stayed off screen")

        // A stale activation and a Space event can precede the end of the
        // compositor transition. Neither may restart the tuck or flash a frame.
        control.applicationActivated(keyboardAge: 0.01, clickAge: 5)
        precondition(!model.switchingSpace)
        var moving = true
        control.simulatedAnimation = { moving }
        control.spaceGesture(.began)
        control.workspaceChanged(space: true)
        control.spaceGesture(.ended)
        await wait(Motion.minimumAfterLift + 0.2)
        precondition(!panel.isVisible && model.switchingSpace)
        moving = false
        await wait(0.42)
        restored()
        var probes = 0
        control.simulatedAnimation = {
            probes += 1
            return probes >= 2
        }
        control.spaceGesture(.began)
        control.spaceGesture(.ended)
        control.workspaceChanged(space: true)
        widths.removeAll()
        await wait(Motion.minimumAfterLift + 0.16)
        precondition(probes >= 2 && model.switchingSpace && !panel.isVisible)
        precondition(widths.last.map { $0 <= cutout + 0.5 } ?? true)
        control.simulatedAnimation = { false }
        await wait(0.42)
        restored()
        control.simulatedAnimation = nil
        print("Late activation, moving desktop and interrupted staging passed")

        // Full-screen suppression mid-settle keeps the panel off screen.
        await wait(0.27)
        control.applicationActivated(keyboardAge: 0.05, clickAge: 10.8)
        control.workspaceChanged(space: true)
        await wait(Motion.desktopQuiet + 0.02)
        control.setSuppressed(true)
        await wait(0.4)
        precondition(!panel.isVisible && model.switchingSpace)
        control.setSuppressed(false)
        await wait(Motion.appSwitchDelay + 0.45)
        restored()
        control.setSuppressed(true)
        control.setSuppressed(true, animated: false)
        precondition(!panel.isVisible && control.inputMonitorCount == 0)
        let cold = NotchPanelController(model.geometry, model.preferences, model.media, model.shelf)
        defer { cold.close() }
        cold.testPointer = control.testPointer
        cold.setSuppressed(true, animated: false)
        cold.model.update(Track(title: "Started in full screen", playing: true))
        cold.setSuppressed(false)
        await wait(0.25)
        precondition(cold.model.switchingSpace && !cold.panel.isVisible)
        await wait(Motion.appSwitchDelay + 0.45)
        precondition(cold.model.state == .live && cold.panel.isVisible)
        checkSize(cold, model.geometry.size(.live, hovering: false))
        print("Switches passed including reversals, destination changes and immediate session hiding")
    }
}
