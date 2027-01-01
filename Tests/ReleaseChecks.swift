import AppKit

extension Diagnostics {
    static func checkRelease(_ geometry: NotchGeometry) async {
        let suite = "Luma.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        precondition(prefs.minimizeDelay == 0.18)
        prefs.shelf = false
        prefs.changed = { _ in preconditionFailure("Changing the delay restarted listeners") }
        prefs.minimizeDelay = 0.46
        precondition(Preferences(defaults: defaults).minimizeDelay == 0.46)
        let shelf = ShelfManager()
        let control = NotchPanelController(geometry, prefs, MediaController(), shelf)
        defer { control.close() }
        let model = control.model
        model.simulateFeedback = true
        let frame = geometry.frame
        let inside = CGPoint(x: frame.midX, y: frame.maxY - 8)
        let outside = CGPoint(x: frame.maxX + 40, y: frame.minY)
        func point(_ p: CGPoint) {
            control.testPointer = p
            control.route()
        }
        // Exercise actual window dispatch with no movement after the press.
        let upperEdge = CGPoint(x: frame.midX, y: frame.maxY)
        point(upperEdge)
        await wait(0.26)
        precondition(model.inside && !control.panel.ignoresMouseEvents)
        click(control)
        await wait(0.6)
        precondition(model.inside && model.state == .open)
        checkSize(control, geometry.open)
        point(outside)
        await wait(0.28)
        precondition(model.state == .open && !model.inside)
        point(inside)
        await wait(0.29)
        precondition(model.state == .open && model.inside)
        point(outside)
        await wait(0.55)
        precondition(model.state == .idle)
        prefs.minimizeDelay = Preferences.delayRange.upperBound
        point(inside)
        await wait(0.04)
        click(control)
        point(outside)
        click(control, outside: true)
        precondition(model.state == .idle)
        prefs.minimizeDelay = 0
        point(inside)
        await wait(0.07)
        click(control)
        await wait(0.48)
        // Simulate AppKit dropping a mouse-up during a drag with Shelf off.
        for type in [NSEvent.EventType.leftMouseDown, .mouseMoved] {
            if type == .mouseMoved { control.testPointer = outside }
            let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: control.panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            _ = control.handle(event)
        }
        await wait(0.065)
        precondition(model.state == .idle && control.panel.ignoresMouseEvents)
        await wait(0.6)
        checkSize(control, geometry.cutout)
        precondition(control.panel.frame == frame)
        // AppKit may dispatch a press after the pointer has already reached the
        // bottom controls. Honor the press but leave transparent pixels clickable.
        let destination = CGPoint(x: frame.midX, y: frame.maxY - geometry.open.height + 22)
        point(inside)
        await wait(0.07)
        control.testPointer = destination
        let queued = NSEvent.mouseEvent(with: .leftMouseDown, location: control.panel.convertPoint(fromScreen: inside),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: control.panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        NSApp.sendEvent(queued)
        precondition(model.state == .open && control.panel.ignoresMouseEvents)
        await wait(0.55)
        precondition(model.state == .open && model.inside && !control.panel.ignoresMouseEvents)
        checkSize(control, geometry.open)
        point(outside)
        await wait(0.65)
        precondition(model.state == .idle && control.panel.ignoresMouseEvents)
        precondition(!control.openAtPress(outside))
        point(inside)
        precondition(control.openAtPress(inside))
        precondition(!control.openAtPress(inside))
        control.workspaceChanged(space: false)
        await wait(0.55)
        precondition(model.state == .open && model.inside)
        checkSize(control, geometry.open)
        point(outside)
        await wait(0.65)
        precondition(model.state == .idle && control.panel.frame == frame)
        print("Click passed: stationary top edge, movement ahead of spring, global fallback, activation and pass-through")
        defaults.set(999.0, forKey: "minimizeDelay")
        precondition(Preferences(defaults: defaults).minimizeDelay == Motion.grace)
        print("Delay passed: default, saved, re-entry, timeout, outside click, immediate, lost mouse-up, bounds")

        model.update(Track(title: "Switch", playing: true))
        await wait(0.45)
        control.switchContext()
        await wait(0.2)
        for event in [false, true, false, true] {
            control.workspaceChanged(space: event)
            await wait(0.055)
            precondition(model.tucked && model.state == .idle && !model.switchingSpace)
        }
        await wait(Motion.desktopQuiet + 0.35)
        precondition(!model.tucked && model.state == .live)
        print("App-switch activation burst kept the tuck until one stable return")

        prefs.changed = nil
        prefs.tuckSpaces = false
        control.applicationActivated(keyboardAge: 0.005, clickAge: 2)
        precondition(!model.switchingSpace && model.state == .live)
        prefs.tuckSpaces = true

        var track = Track(title: "Sample", playing: true, duration: 200)
        model.update(track)
        model.expand()
        model.select(.timer)
        var changes = 0
        let observation = model.objectWillChange.sink { changes += 1 }
        for n in 1...100 {
            track.title = "Update \(n)"
            model.update(track)
        }
        observation.cancel()
        precondition(changes == 0 && model.track.title == "Update 100")
        model.select(.music)
        model.show(.init(kind: .volume, level: 0.3))
        model.cancelHUD()
        precondition(model.state == .live)
        let enabled = Preferences(defaults: defaults)
        enabled.shelf = true
        let player = IslandModel(geometry, enabled, MediaController(), shelf)
        defer { player.invalidate() }
        player.update(track)
        player.expand()
        shelf.add([URL(fileURLWithPath: "/tmp/Luma-test")])
        track.playing = false
        player.update(track)
        precondition(player.page == .files)
        player.select(.music)
        track.artist = "Later metadata"
        player.update(track)
        precondition(player.page == .music)
        print("Off-page notifications", changes, "of 100. HUD cancellation and paused update passed")

        enabled.timer.minutes = 9
        enabled.timer.start()
        let deadline = enabled.timer.deadline
        enabled.tuckTabs = false
        enabled.tuckSpaces = false
        enabled.hideFullscreen = false
        enabled.lockAnimation = false
        enabled.glow = false
        enabled.media = false
        enabled.shelf = false
        enabled.focus = false
        enabled.hud = false
        enabled.battery = false
        enabled.headphones = false
        enabled.meetings = true
        enabled.icon = false
        enabled.haptics = false
        enabled.width = 2
        enabled.height = -2
        enabled.minimizeDelay = 2
        defaults.set(true, forKey: "LumaTourSeen")
        var actions: [String] = []
        enabled.changed = { actions.append($0) }
        enabled.restoreDefaults()
        precondition(actions == ["reset"] && defaults.bool(forKey: "LumaTourSeen"))
        precondition(enabled.timer.minutes == 25 && enabled.timer.deadline == deadline && deadline != nil)
        enabled.timer.cancel()
        for p in [enabled, Preferences(defaults: defaults)] {
            precondition(p.tuckTabs && p.tuckSpaces && p.hideFullscreen && p.lockAnimation && p.glow)
            precondition(p.media && p.shelf && p.focus && p.hud && p.battery && p.headphones)
            precondition(!p.meetings && p.icon && p.haptics)
            precondition(p.width == 0 && p.height == 0 && p.minimizeDelay == Motion.grace)
        }
        print("Factory preferences, persistence, timer preservation and single refresh passed")

        let decoder = StreamDecoder(maximumLineBytes: 128)
        var packets = [Track]()
        func feed(_ text: String) { decoder.feed(Data(text.utf8)) { packets.append($0) } }
        feed(String(repeating: "x", count: 120))
        feed(String(repeating: "x", count: 20))
        feed("null\n{\"payload\":{\"title\":\"Recovered\",\"durationMicros\":1e40,\"playbackRate\":1e35}}\n")
        precondition(packets.count == 1 && packets[0].title == "Recovered")
        precondition(packets[0].duration == 0 && packets[0].rate == 1)
        feed("{\"diff\":true,\"payload\":{\"title\":null}}\n")
        precondition(packets.count == 2 && packets[1].title.isEmpty)
        feed("{\"payload\":{\"title\":\"First\",\"artist\":\"Artist A\",\"durationMicros\":180000000,\"playing\":true}}\n")
        feed("{\"diff\":true,\"payload\":{\"title\":\"Second\"}}\n")
        precondition(packets.count == 4 && packets[3].title == "Second" && packets[3].artist.isEmpty && packets[3].duration == 0)
        let normShelf = ShelfManager()
        normShelf.add([URL(fileURLWithPath: "/tmp/a/../Luma-norm"), URL(fileURLWithPath: "/tmp/Luma-norm")])
        precondition(normShelf.urls.count == 1)
        print("Oversized input recovery, invalid timing, cleared title/artist/duration and shelf dedup passed")
    }
}
