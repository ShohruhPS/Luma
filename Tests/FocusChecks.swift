import AppKit

extension Diagnostics {
    static func checkFocus(_ geometry: NotchGeometry) async {
        let suite = "Luma.focus.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let model = IslandModel(geometry, preferences, MediaController(), ShelfManager())
        model.simulateFeedback = true
        defer { model.invalidate() }
        let monitor = FocusChanges()
        monitor.start { model.present($0) }
        defer { monitor.stop() }

        let on = #"{"eventMessage":"show focus mode banner: activity: <private>, isOn: true"}"#
        let off = #"{"eventMessage":"show focus mode banner: activity: <private>, isOn: false"}"#
        for invalid in ["Filtering the log data", "{}", "{", on.replacingOccurrences(of:"true",with:"<private>"),
                        off.replacingOccurrences(of:"show focus mode banner:",with:"show another banner:")] {
            precondition(FocusStream.state(invalid) == nil)
        }
        func deliver(_ line: String) {
            guard let enabled = FocusStream.state(line) else { preconditionFailure("Unrecognized Focus event") }
            monitor.received(enabled)
        }

        precondition(model.notice == nil)
        monitor.received(nil)
        deliver(on)
        deliver(on)
        await wait(0.55)
        precondition(model.notice == .focus(true) && model.feedbackLog.count == 1)
        deliver(off)
        precondition(model.notice == .focus(false) && model.feedbackLog.count == 2)
        monitor.received(nil)
        monitor.stop()
        await wait(0.52)
        precondition(model.feedbackLog.count == 2)
        monitor.start { model.present($0) }
        model.expand()
        deliver(on)
        deliver(off)
        precondition(model.state == .open)
        model.dismiss()
        await wait(0.2)
        precondition(model.notice == .focus(false) && model.feedbackLog.count == 3)
        model.show(.init(kind: .volume, level: 0.4))
        deliver(on)
        precondition(model.state == .hud)
        model.cancelHUD()
        precondition(model.notice == .focus(true))
        model.beginSpaceSwipe()
        deliver(off)
        precondition(model.state == .idle && model.notice == nil)
        model.finishSpaceSwipe()
        precondition(model.notice == .focus(false))
        model.expand()
        deliver(on)
        preferences.focus = false
        model.clearDisabledAlerts()
        preferences.focus = true
        model.dismiss()
        await wait(0.2)
        precondition(model.state == .idle && model.notice == nil)
        model.expand()
        deliver(off)
        await wait(4.1)
        model.dismiss()
        await wait(0.25)
        precondition(model.state == .idle && model.notice == nil)
        print("Focus passed. On, off, duplicate signals, stop, restart, player, HUD, swipe, preference and expiry.")
    }
}
