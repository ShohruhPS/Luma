import AppKit

extension Diagnostics {
    // Test-only process counters. They don't include the display, WindowServer
    // or the media helper, and are not a whole-device battery measurement.
    private static func counters() -> rusage_info_v6 {
        var usage = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        precondition(result == 0)
        return usage
    }

    private static func measure(_ name: String, _ work: () async -> Void) async {
        let before = counters()
        let start = ProcessInfo.processInfo.systemUptime
        await work()
        let end = counters()
        print(name, "seconds", ProcessInfo.processInfo.systemUptime - start,
              "process mJ", Double(end.ri_energy_nj - before.ri_energy_nj) / 1e6,
              "interrupt wakeups", end.ri_interrupt_wkups - before.ri_interrupt_wkups,
              "instructions", end.ri_instructions - before.ri_instructions,
              "MT", SpaceSwipeSource.shared.connected)
    }

    static func checkEnergy(_ app: LumaApp, _ g: NotchGeometry) async {
        app.media.stop()
        let control = app.panel(for:g)
        let m = control.model
        control.testPointer = CGPoint(x:g.frame.minX - 50, y:g.frame.minY)
        m.simulateFeedback = true
        control.setSuppressed(false)
        control.route()
        m.update(Track())
        await wait(0.9)
        precondition(control.inputMonitorCount > 0 && !control.monitoringShortcuts)
        precondition(!control.needsSwipeInput && !SpaceSwipeSource.shared.connected)
        await measure("Idle") { await wait(4) }
        let cover = artwork()!
        let png = NSBitmapImageRep(cgImage:cover).representation(using:.png,properties:[:])!
        let json = Data(("{\"payload\":{\"title\":\"Sample\",\"durationMicros\":300000000,\"playing\":true,\"artworkData\":\"" +
                         png.base64EncodedString() + "\"}}\n").utf8)
        let decoder = StreamDecoder()
        decoder.feed(json) { m.update($0) }
        await wait(0.75)
        precondition(m.state == .live && m.track.cover != nil)
        precondition(control.needsSwipeInput)
        let monitors = control.inputMonitorCount
        let available = SpaceSwipeSource.shared.connected
        let first = m.track.cover
        await measure("Compact") { await wait(4) }
        var changes = 0
        let token = m.objectWillChange.sink { changes += 1 }
        await measure("Repeated artwork") {
            for _ in 0..<40 {
                autoreleasepool { decoder.feed(json) { m.update($0) } }
                await wait(0.05)
            }
        }
        print("Repeated artwork notifications", changes)
        token.cancel()
        precondition(changes == 0 && m.track.cover === first)
        m.expand()
        await wait(0.8)
        await measure("Expanded") { await wait(4) }
        control.setSuppressed(true)
        await wait(0.6)
        precondition(control.inputMonitorCount == 0 && !SpaceSwipeSource.shared.connected)
        var hiddenChanges = 0
        let observer = m.objectWillChange.sink { hiddenChanges += 1 }
        await measure("Hidden") {
            var track = m.track
            for n in 1...20 {
                track.title = "Hidden \(n)"
                m.update(track)
                await wait(0.1)
            }
        }
        print("Hidden notifications", hiddenChanges)
        observer.cancel()
        precondition(hiddenChanges == 0)
        control.setSuppressed(false)
        await wait(Motion.appSwitchDelay + 0.35)
        precondition(m.state == .live && m.track.title == "Hidden 20" && control.panel.frame == g.frame)
        precondition(control.inputMonitorCount == monitors && SpaceSwipeSource.shared.connected == available)
        control.spaceGesture(.began)
        await wait(0.2)
        precondition(control.needsSwipeInput && SpaceSwipeSource.shared.connected == available)
        control.spaceGesture(.ended)
        await wait(0.75)
        precondition(m.switchingSpace && !control.panel.isVisible)
        control.workspaceChanged(space: true)
        await wait(Motion.desktopQuiet + 0.35)
        precondition(m.state == .live && !m.switchingSpace)
        m.update(Track())
        await wait(0.7)
        precondition(!SpaceSwipeSource.shared.connected && !control.monitoringShortcuts)
        await measure("Rest after playback") { await wait(4) }
        // Regression coverage for a provider changing or explicitly clearing
        // the image without changing track title or playback state.
        let jpeg = NSBitmapImageRep(cgImage:cover).representation(using:.jpeg,properties:[:])!
        let changed = Data(("{\"diff\":true,\"payload\":{\"artworkData\":\"" +
                             jpeg.base64EncodedString() + "\"}}\n").utf8)
        var replacement: CGImage?
        decoder.feed(changed) { replacement = $0.cover }
        precondition(replacement != nil && replacement !== first)
        decoder.feed(Data("{\"diff\":true,\"payload\":{\"artworkData\":null}}\n".utf8)) { replacement = $0.cover }
        precondition(replacement == nil)
        decoder.feed(json) { replacement = $0.cover }
        precondition(replacement != nil)
        m.pointer(true)
        precondition(control.needsSwipeInput && SpaceSwipeSource.shared.connected == available)
        m.pointer(false)
        precondition(!SpaceSwipeSource.shared.connected)
        print("Input reactivation, held swipe, artwork replacement and clearing passed")
        app.sleep()
        precondition(!SpaceSwipeSource.shared.connected)
    }
}
