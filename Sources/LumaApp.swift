import SwiftUI

@main
@MainActor
final class LumaApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let preferences = Preferences()
    let media = MediaController()
    let hud = HUDController()
    let shelf = ShelfManager()
    let battery = BatteryMonitor()
    let headphones = HeadphoneMonitor()
    let focus = FocusChanges()
    private var timerFinishedDuringSleep = false
    let meetings = MeetingMonitor()
    private var status: NSStatusItem?
    private var settings: NSWindow?
    private var welcome: NSWindow?
    private var sleeping = false
    private var locked = false
    private var unlockedWhileAsleep = false
    private var hiddenDisplays: Set<CGDirectDisplayID> = []
    private var displayCheck: Task<Void,Never>?
    private var confirmingTransition = false
    private var presentationObserver: NSKeyValueObservation?
    private let sessionPulse = SessionPulse()
    private var screens: [NotchGeometry] = []
    private var panels: [CGDirectDisplayID: NotchPanelController] = [:]

    static func main() {
        if CommandLine.arguments.dropFirst().first == HeadphoneMonitor.batteryArgument {
            HeadphoneMonitor.writeBatterySnapshot()
            return
        }
        let app = NSApplication.shared
        let delegate = LumaApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if PUBLIC_UPDATES
        _ = Updates.controller
        #endif
        preferences.showTour = { [weak self] in self?.showWelcome() }
        preferences.changed = { [weak self] key in
            guard let self else { return }
            switch key {
            case "reset":
                self.sessionPulse.clear()
                self.configureIcon()
                self.refresh(force: true)
            case "icon": self.configureIcon()
            case "haptics": break
            case "tuckTabs", "tuckSpaces":
                self.panels.values.forEach { $0.switchPreferencesChanged() }
                self.configureSwitchInput()
            case "glow": self.panels.values.forEach { $0.model.objectWillChange.send() }
            case "lockAnimation": self.sessionPulse.clear()
            case "hideFullscreen": self.updateDisplays()
            case "headphones", "focus", "meetings":
                self.configureAlerts(changed: key)
                if key == "headphones" && !self.preferences.media && !self.preferences.shelf {
                    self.refresh(force: true, panelsOnly: true)
                    break
                }
                self.panels.values.forEach { $0.model.clearDisabledAlerts() }
            case "hud":
                if !self.preferences.hud {
                    self.hud.stop()
                    self.panels.values.forEach { $0.model.cancelHUD() }
                } else if !self.sleeping, !self.locked, let screen = self.screens.first {
                    self.hud.start(display: screen.id)
                }
            case "battery":
                if self.preferences.battery { self.startPower() }
                else {
                    self.battery.stop()
                    self.panels.values.forEach { $0.model.cancelPower() }
                }
            case "shelf", "media", "width", "height":
                if key == "shelf" && !self.preferences.shelf { self.shelf.disable() }
                if key == "media" && !self.preferences.media { self.media.stop() }
                self.refresh(force: true, panelsOnly: true)
            default: break
            }
        }
        preferences.timer.changed = { [weak self] finished in
            guard let self else { return }
            if self.sleeping || self.locked {
                self.timerFinishedDuringSleep = finished
                return
            }
            for g in self.screens { self.panel(for:g).model.timerChanged(finished) }
        }
        media.onChange = { [weak self] track in
            guard let self, !self.sleeping, !self.locked else { return }
            for g in self.screens {
                self.panels[g.id]?.model.update(track)
            }
        }
        hud.onChange = { [weak self] value in
            guard let self, !self.sleeping, !self.locked, self.preferences.hud else { return }
            for g in self.screens { self.panel(for: g).model.show(value) }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reconfigure),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        workspace.addObserver(self, selector: #selector(foregroundChanged),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displayEvent),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        presentationObserver = NSApp.observe(\.currentSystemPresentationOptions, options: [.new]) { [weak self] _,_ in
            Task { @MainActor in self?.displayEvent() }
        }
        let events = DistributedNotificationCenter.default()
        events.addObserver(self, selector: #selector(sessionLocked), name: .init("com.apple.screenIsLocked"), object: nil)
        events.addObserver(self, selector: #selector(sessionUnlocked), name: .init("com.apple.screenIsUnlocked"), object: nil)
        configureIcon()
        #if !DIAGNOSTICS
        locked = (CGSessionCopyCurrentDictionary() as? [String:Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        #endif
        refresh(force: true)
        welcomeIfNeeded()
        #if DIAGNOSTICS
        Task { await Diagnostics.run(self) }
        #elseif !PUBLIC_UPDATES
        // A local launch can open the real panel directly for device checks.
        if CommandLine.arguments.contains("--earbuds"), preferences.headphones,
           let panel = panels.values.first(where: { !$0.suppressed }) {
            panel.model.expand()
            panel.model.select(.earphones)
        }
        #endif
    }

    // The same panel stays in place from the first idle peek through full playback.
    func panel(for geometry: NotchGeometry) -> NotchPanelController {
        if let existing = panels[geometry.id] { return existing }
        let panel = NotchPanelController(geometry, preferences, media, shelf)
        panels[geometry.id] = panel
        panel.setSuppressed(hiddenDisplays.contains(geometry.id) || sessionPulse.active, animated: false)
        panel.model.onPresentationChange = { [weak self] in self?.configureSwitchInput() }
        configureSwitchInput()
        return panel
    }

    private func startPower() {
        guard preferences.battery, !sleeping, !locked, !screens.isEmpty else { return }
        battery.start { [weak self] reading, alert in
            guard let self, !self.sleeping, !self.locked else { return }
            for screen in self.screens where alert != nil || self.panels[screen.id]?.model.state == .battery {
                self.panel(for: screen).model.power(reading, alert: alert)
            }
        }
    }

    private func configureAlerts(changed key: String? = nil) {
        guard !sleeping, !locked, !screens.isEmpty else { return }
        // Changing one preference shouldn't rescan Bluetooth or query the
        // calendar for unrelated settings. A full refresh already calls stop().
        if key == nil || key == "headphones" {
            if preferences.headphones {
                headphones.changed = { [weak self] device in
                    self?.preferences.earphones.changed(device)
                    self?.alert(.device(device))
                }
                headphones.updated = { [weak self] device in
                    self?.preferences.earphones.changed(device)
                    self?.panels.values.forEach { $0.model.updateDevice(device) }
                }
                headphones.start()
            } else { headphones.stop() }
        }
        if key == nil || key == "focus" {
            if preferences.focus { focus.start { [weak self] in self?.alert($0) } }
            else { focus.stop() }
        }
        if key == nil || key == "meetings" {
            if preferences.meetings {
                meetings.start { [weak self] in self?.alert($0) }
            } else {
                meetings.stop()
            }
        }
    }
    private func alert(_ notice: Notice) {
        guard !sleeping, !locked else { return }
        for g in screens { panel(for:g).model.present(notice) }
    }
    private func stop() {
        displayCheck?.cancel()
        confirmingTransition = false
        headphones.stop()
        focus.stop()
        meetings.stop()
        battery.stop()
        media.stop()
        hud.stop()
        closePanels()
    }
    private func closePanels() {
        SpaceSwipeSource.shared.stop()
        panels.values.forEach { $0.close() }
        panels.removeAll()
    }

    @objc func sleep() { sleeping = true; sessionPulse.clear(); stop() }
    @objc private func sessionLocked() {
        guard !locked else { return }
        locked = true
        unlockedWhileAsleep = false
        stop()
        sessionPulse.clear()
        if !sleeping { pulse(true) }
    }
    @objc private func sessionUnlocked() {
        guard locked else { return }
        locked = false
        unlockedWhileAsleep = true
        if !sleeping { wake() }
    }
    private func pulse(_ locked: Bool) {
        guard preferences.lockAnimation, let screen = screens.first,
              !hiddenDisplays.contains(screen.id) else { return }
        sessionPulse.show(locked:locked, on:screen)
        if !locked {
            panels.values.forEach { $0.setSuppressed(true, animated: false) }
            sessionPulse.onEnd = { [weak self] in
                guard let self, !self.locked, !self.sleeping else { return }
                // The unlock animation has already finished. There is no
                // desktop slide to wait for when handing the panel back.
                for (id, panel) in self.panels {
                    panel.setSuppressed(self.hiddenDisplays.contains(id), animated: false)
                }
            }
        }
    }
    @objc private func foregroundChanged() { scheduleDisplayCheck(transition: false) }
    @objc private func displayEvent() { scheduleDisplayCheck(transition: true) }
    private func scheduleDisplayCheck(transition: Bool) {
        guard preferences.hideFullscreen, !screens.isEmpty, !sleeping, !locked else { return }
        // An ordinary app switch needs just one window list. Preserve a
        // pending confirmation if activation arrives in the middle of a slide.
        confirmingTransition = confirmingTransition || transition
        displayCheck?.cancel()
        let settling = confirmingTransition
        let check = Task { [weak self] in
            // Keep both samples inside the decision awaited by the panel.
            // A separate late correction could cut a reveal in half.
            do { try await Task.sleep(for: .milliseconds(settling ? 165 : 55)) } catch { return }
            guard let self, !Task.isCancelled, self.preferences.hideFullscreen else { return }
            let candidate = await FullScreenContext.sample(self.screens)
            guard !Task.isCancelled else { return }
            if settling || candidate != self.hiddenDisplays {
                do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                guard !Task.isCancelled else { return }
                let latest = await FullScreenContext.sample(self.screens)
                guard !Task.isCancelled else { return }
                if let latest, latest == candidate {
                    self.applyVisibility(latest)
                } else if latest != self.hiddenDisplays {
                    // A window moved between the samples. Confirm once more
                    // while tucked, and discard the result if another event wins.
                    do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                    guard !Task.isCancelled else { return }
                    if let stable = await FullScreenContext.sample(self.screens), !Task.isCancelled,
                       latest == nil || stable == latest { self.applyVisibility(stable) }
                }
            }
            if !Task.isCancelled { self.confirmingTransition = false }
        }
        displayCheck = check
        for panel in panels.values { panel.displayCheckStarted(check) }
    }
    private func updateDisplays() {
        guard !sleeping, !locked else { return }
        displayCheck?.cancel()
        confirmingTransition = false
        applyVisibility(preferences.hideFullscreen ? FullScreenContext.displays(screens) : [])
    }
    private func applyVisibility(_ hidden: Set<CGDirectDisplayID>) {
        guard !sleeping, !locked, preferences.hideFullscreen || hidden.isEmpty else { return }
        guard hidden != hiddenDisplays else { return }
        hiddenDisplays = hidden
        if !hidden.isEmpty { sessionPulse.clear() }
        for (id, panel) in panels {
            panel.setSuppressed(hidden.contains(id) || sessionPulse.active,
                                animated: !sessionPulse.active)
        }
    }
    @objc func wake() {
        sleeping = false
        guard !locked else { return }
        refresh(force: true)
        welcomeIfNeeded()
        if unlockedWhileAsleep && !timerFinishedDuringSleep {
            unlockedWhileAsleep = false
            pulse(false)
        }
        if timerFinishedDuringSleep && !screens.isEmpty {
            unlockedWhileAsleep = false
            timerFinishedDuringSleep = false
            alert(.finished)
        }
    }
    @objc private func reconfigure() { refresh(force: false); displayEvent() }

    private func refresh(force: Bool, panelsOnly: Bool = false) {
        guard !sleeping, !locked else { return }
        let current = NSScreen.screens.compactMap {
            NotchGeometry($0, width: preferences.width, height: preferences.height)
        }
        guard force || current != screens else { return }
        // Rebuilding the hit regions or alignment on the same displays
        // should not restart audio, Bluetooth, calendar or power observers.
        let preserveServices = panelsOnly && !current.isEmpty && current.map(\.id) == screens.map(\.id)
        if preserveServices { closePanels() } else { stop() }
        screens = current
        updateDisplays()
        guard let primary = screens.first else { return }
        if !preserveServices {
            startPower()
            configureAlerts()
            if preferences.hud { hud.start(display: primary.id) }
        }
        if preferences.media || preferences.shelf || preferences.timer.active || preferences.headphones {
            for screen in screens {
                let controller = panel(for: screen)
                if preserveServices && preferences.media { controller.model.update(media.track) }
            }
            if preferences.media { media.start() }
        }
        if timerFinishedDuringSleep {
            unlockedWhileAsleep = false
            timerFinishedDuringSleep = false
            alert(.finished)
        }
    }

    private func configureSwitchInput() {
        panels.values.forEach { $0.updateShortcuts() }
        guard preferences.tuckSpaces, !locked, !sleeping,
              panels.values.contains(where: { $0.needsSwipeInput }) else {
            SpaceSwipeSource.shared.stop()
            return
        }
        // Starting again would reset the current gesture's origin mid-swipe.
        guard !SpaceSwipeSource.shared.connected else { return }
        SpaceSwipeSource.shared.start { [weak self] edge in
            guard let self, !self.sleeping, !self.locked else { return }
            for controller in self.panels.values { controller.spaceGesture(edge) }
        }
    }

    private func configureIcon() {
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        guard preferences.icon else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let symbol = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Luma Settings")
        item.button?.image = symbol?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        item.button?.target = self
        item.button?.action = #selector(statusClick)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        status = item
    }

    @objc private func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = status?.button {
            let menu = NSMenu()
            menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
            menu.addItem(withTitle: "Quit Luma", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
        } else { openSettings() }
    }

    private func welcomeIfNeeded() {
        #if !DIAGNOSTICS
        if welcome == nil && !UserDefaults.standard.bool(forKey:"LumaTourSeen") { showWelcome() }
        #endif
    }

    private func showWelcome() {
        guard !locked, !sleeping else { return }
        if welcome == nil {
            let guide = Welcome { [weak self] in self?.welcome?.close() }
            let window = NSWindow(contentViewController:NSHostingController(rootView:guide))
            window.title = "Welcome to Luma"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled,.closable,.fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            welcome = window
        }
        NSApp.activate(ignoringOtherApps:true)
        welcome?.makeKeyAndOrderFront(nil)
    }

    @objc func openSettings() {
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(options: preferences)))
            window.title = "Luma Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === welcome {
            UserDefaults.standard.set(true, forKey:"LumaTourSeen")
            welcome = nil
        }
        if notification.object as? NSWindow === settings { settings = nil }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        stop()
        presentationObserver = nil
        sessionPulse.clear()
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
}
