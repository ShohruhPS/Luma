import SwiftUI

extension Diagnostics {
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
        await wait(0.54)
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
            await wait(0.5)
            model.onPath = capture
            precondition(first != nil && first! >= Motion.desktopQuiet && first! < 0.32)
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
        await wait(0.48)
        check("Full-screen reveal", widths, growing: true)
        restored()
        precondition(model.track.title == "New track")

        // A second, deliberate switch partway through the first reveal wins.
        selectApp()
        await wait(Motion.appSwitchDelay + 0.11)
        precondition(model.state == .live && control.path.boundingRect.width < live)
        selectApp()
        precondition(model.switchingSpace)
        await wait(0.265)
        checkSize(control, model.geometry.cutout)
        await wait(0.8)
        restored()

        // Full-screen reversals still wait for the destination to settle.
        control.setSuppressed(true)
        await wait(0.055)
        control.setSuppressed(false)
        await wait(0.23)
        precondition(model.switchingSpace && !panel.isVisible)
        await wait(0.5)
        restored()

        // A slow window check must block even the empty staging frame. If
        // replaced, completing the first check must never release the second.
        selectApp()
        control.workspaceChanged(space: true)
        let first = AsyncStream<Void>.makeStream()
        let second = AsyncStream<Void>.makeStream()
        control.displayCheckStarted(Task { for await _ in first.stream {} })
        await wait(Motion.desktopQuiet + 0.10)
        precondition(model.switchingSpace && !panel.isVisible)
        control.displayCheckStarted(Task { for await _ in second.stream {} })
        first.continuation.finish()
        await wait(Motion.desktopQuiet + 0.10)
        precondition(model.switchingSpace && !panel.isVisible)
        second.continuation.finish()
        await wait(0.39)
        restored()
        print("Late activations, repeated Spaces and superseded display checks held the panel off screen")

        selectApp()
        control.workspaceChanged(space: true)
        let fullScreen = AsyncStream<Void>.makeStream()
        control.displayCheckStarted(Task { for await _ in fullScreen.stream {} })
        await wait(Motion.desktopQuiet + 0.08)
        control.setSuppressed(true)
        fullScreen.continuation.finish()
        await wait(0.4)
        precondition(!panel.isVisible && model.switchingSpace)
        control.setSuppressed(false)
        await wait(0.72)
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
        await wait(0.48)
        precondition(cold.model.state == .live && cold.panel.isVisible)
        checkSize(cold, model.geometry.size(.live, hovering: false))
        print("Switches passed including reversals, destination changes and immediate session hiding")
    }
}
