// SPDX-License-Identifier: GPL-3.0-only
// Window configuration adapted from boring.notch's BoringNotchWindow. See NOTICE.md.
import SwiftUI

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class IslandHost: NSHostingView<NotchView> {
    weak var controller: NotchPanelController?

    private var islandArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let islandArea { removeTrackingArea(islandArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited,
            .mouseMoved, .inVisibleRect, .enabledDuringMouseDrag], owner: self, userInfo: nil)
        addTrackingArea(area)
        islandArea = area
    }

    override func mouseEntered(with event: NSEvent) { controller?.route() }
    override func mouseExited(with event: NSEvent) { controller?.route() }
    // The local event monitor already routes movement before AppKit dispatches it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        if controller?.receivingFiles == true { return self }
        guard controller?.contains(convert(point, from: superview)) == true else { return nil }
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource as? FileDragView == nil,
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.availableType(from: [.fileURL]) != nil,
              let controller else { return [] }
        return controller.updateDrop(at: convert(sender.draggingLocation, from: nil))
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { controller?.endDrop() }
    override func draggingEnded(_ sender: NSDraggingInfo) { controller?.endDrop() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingUpdated(sender) == .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard draggingUpdated(sender) == .copy, let controller else { return false }
        return controller.acceptDrop(sender.draggingPasteboard)
    }

}

@MainActor
final class NotchPanelController {
    let panel: NSPanel
    let model: IslandModel
    private var host: IslandHost?
    private(set) var suppressed = false
    private(set) var path: Path {
        didSet { hitBounds = path.boundingRect }
    }
    private var hitBounds: CGRect
    private var monitors: [Any] = []
    private var shortcuts: Any?
    private var swipeMonitor: Any?
    private let shortcutAccess = AXIsProcessTrusted() || CGPreflightListenEventAccess()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var drag = false
    private(set) var receivingFiles = false
    private var swipe = Swipe()
    private var entered = false
    private var gestureHeld = false
    private enum Destination {
        case waitingForSpace, application, arrived

        var delay: TimeInterval {
            switch self {
            case .waitingForSpace: Motion.desktopFallback
            case .application: Motion.appSwitchDelay
            case .arrived: Motion.desktopQuiet
            }
        }
    }
    private var destination = Destination.arrived
    private var destinationCheck: Task<Void, Never>?
    private var pendingOrderOut: Task<Void, Never>?
    private var tuckEnds = -Double.infinity
    private var pendingReturn: Task<Void, Never>?
    private var pendingActivation: Task<Void, Never>?
    private var gestureGuard: Task<Void, Never>?
    private var lastActivation = -Double.infinity
    private var lastSpaceReturn = -Double.infinity
    private var lastPointerPress = -Double.infinity
    private var valid = true

    // Retain the raw gesture source through finger-up, even when the tuck
    // has already reached the idle outline. Ordinary hover uses AppKit.
    var needsSwipeInput: Bool {
        valid && !suppressed && (gestureHeld || model.state != .idle || model.inside ||
                                (model.switchingSpace && model.track.playing))
    }
    #if DIAGNOSTICS
    var inputMonitorCount: Int { monitors.count + (shortcuts == nil ? 0 : 1) + (swipeMonitor == nil ? 0 : 1) }
    var monitoringShortcuts: Bool { shortcuts != nil }
    #endif

    init(_ geometry: NotchGeometry, _ preferences: Preferences, _ media: MediaController, _ shelf: ShelfManager) {
        let model = IslandModel(geometry, preferences, media, shelf)
        self.model = model
        path = model.shape.path(in: CGRect(origin: .zero, size: NotchGeometry.canvas))
        hitBounds = path.boundingRect
        panel = OverlayPanel(contentRect: geometry.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.isMovable = false
        panel.backgroundColor = .clear
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.level = .mainMenu + 3
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        panel.tabbingMode = .disallowed
        panel.isRestorable = false
        panel.isExcludedFromWindowsMenu = true
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        // A transparent, idle notch needs no SwiftUI render tree. Warm it on
        // approach, before the first interactive frame or incoming live activity.
        model.prepareSurface = { [weak self] in self?.mount() }
        if model.state != .idle { mount() }
        installInput()
        route()
    }

    private func installInput() {
        guard valid, !suppressed, monitors.isEmpty else { return }
        let preferences = model.preferences
        // AppKit hitTest alone cannot pass an event through a different process's window.
        // While ignored, receive the next pointer movement via the non-consuming monitor.
        if preferences.shelf {
            if let fileMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp],
                handler: { [weak self] event in
                    guard let self, self.valid, !self.suppressed, !self.model.switchingSpace else { return }
                    #if DIAGNOSTICS
                    if self.testPointer != nil { return }
                    #endif
                    if event.type == .leftMouseUp {
                        if self.drag { self.dragFinished() }
                        if self.receivingFiles && !self.model.dropping { self.endDrop() }
                        return
                    }
                    let position = NSEvent.mouseLocation
                    let frame = self.model.geometry.frame
                    let point = CGPoint(x: position.x - frame.minX, y: frame.maxY - position.y)
                    if self.inDropRange(point) {
                        guard !self.receivingFiles,
                              NSPasteboard(name: .drag).availableType(from: [.fileURL]) != nil else { return }
                        // The window normally passes events through. Arm it only
                        // for a file drag crossing the approach to the notch.
                        self.mount()
                        self.receivingFiles = true
                        self.panel.ignoresMouseEvents = false
                    } else if self.receivingFiles { self.endDrop() }
                }) { monitors.append(fileMonitor) }
        }
        let mouse: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown,
                                             .otherMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mouse,
            handler: { [weak self] event in
                guard let self else { return }
                #if DIAGNOSTICS
                if self.testPointer != nil { return }
                #endif
                // AppKit may deliver the end of a control drag to another
                // window. A plain move or new press ends that capture too.
                if event.type.isButtonDown { self.lastPointerPress = event.timestamp }
                self.drag = false
                if self.receivingFiles { self.endDrop() }
                self.route()
                if event.type.isButtonDown && !self.entered {
                    if event.type == .leftMouseDown && self.watchingForSwitch &&
                       ProcessInfo.processInfo.systemUptime - self.lastActivation > 0.25,
                       TabSwitch.inTabStrip(NSEvent.mouseLocation) {
                        self.switchContext()
                    } else { self.model.dismiss() }
                }
            }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mouse.union([.leftMouseDragged, .leftMouseUp, .scrollWheel, .swipe]),
            handler: { [weak self] event in
                guard let self else { return event }
                #if DIAGNOSTICS
                if self.testPointer != nil { return event }
                #endif
                return self.handle(event)
            }) { monitors.append(local) }
        observeSwitches()
    }

    private func removeInput() {
        removeSwitchInput()
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func removeSwitchInput() {
        if let shortcuts { NSEvent.removeMonitor(shortcuts) }
        shortcuts = nil
        if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }
        swipeMonitor = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    private func mount() {
        guard valid, host == nil else { return }
        let host = IslandHost(rootView: NotchView(model: model))
        self.host = host
        host.sizingOptions = []
        host.controller = self
        if model.preferences.shelf { host.registerForDraggedTypes([.fileURL]) }
        host.frame = CGRect(origin: .zero, size: NotchGeometry.canvas)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        model.onPath = { [weak self] outline in
            guard let self else { return }
            self.path = outline
            self.route()
        }
        if !suppressed { panel.orderFrontRegardless() }
        host.layoutSubtreeIfNeeded()
    }

    func setSuppressed(_ hidden: Bool, animated: Bool = true) {
        guard valid, suppressed != hidden || (hidden && !animated && pendingOrderOut != nil) else { return }
        suppressed = hidden
        if hidden {
            removeInput()
            gestureGuard?.cancel()
            gestureHeld = false
            destination = .application
            hideDuringSlide(animated: animated)
        } else {
            installInput()
            if animated {
                // Full-screen detection can clear before the Space stops moving.
                scheduleReturn()
            } else {
                prepareReturn()
                model.finishSpaceSwipe()
                route()
            }
        }
        model.onPresentationChange?()
    }

    private func inDropRange(_ point: CGPoint) -> Bool {
        let g = model.geometry
        let expanded = model.state == .open
        let width = expanded ? g.open.width : g.cutout.width + 104
        let height = expanded ? g.open.height : g.cutout.height + 32
        return abs(point.x - NotchGeometry.canvas.width / 2) <= width / 2 &&
               point.y >= 0 && point.y <= height
    }

    func updateDrop(at point: CGPoint) -> NSDragOperation {
        guard valid, !suppressed, !model.switchingSpace, model.preferences.shelf, inDropRange(point) else {
            endDrop()
            return []
        }
        if !receivingFiles {
            receivingFiles = true
            panel.ignoresMouseEvents = false
        }
        entered = false
        let dx = point.x - NotchGeometry.canvas.width / 2
        let g = model.geometry
        let overCard = point.y >= g.cutout.height + 8 && point.y <= g.open.height - 18 &&
                       abs(dx) >= 5 && abs(dx) <= g.open.width / 2 - 22
        let zone: ShelfZone? = overCard ? (dx < 0 ? .shelf : .airDrop) : nil
        model.target(zone)
        return zone == nil ? [] : .copy
    }

    func acceptDrop(_ board: NSPasteboard) -> Bool {
        defer { endDrop() }
        return model.drop(ShelfManager.files(on: board))
    }

    func endDrop() {
        guard receivingFiles else { return }
        receivingFiles = false
        panel.ignoresMouseEvents = true
        model.cancelDrop()
        route()
        if model.state == .open && !entered { model.dismiss() }
    }

    func dragFinished() {
        drag = false
        route()
    }

    private var watchingForSwitch: Bool {
        valid && model.preferences.tuckTabs && !receivingFiles && !model.switchingSpace && !model.tucked && (model.track.playing || model.state == .open)
    }

    func switchPreferencesChanged() {
        guard valid else { return }
        let prefs = model.preferences
        if !prefs.tuckSpaces {
            gestureGuard?.cancel()
            gestureHeld = false
            pendingReturn?.cancel()
            if model.switchingSpace && !suppressed {
                prepareReturn()
                model.finishSpaceSwipe()
                route()
            }
        }
        if !prefs.tuckTabs {
            pendingActivation?.cancel()
            if model.tucked && !suppressed { model.appActivated() }
        }
        updateShortcuts()
    }

    private func observeSwitches() {
        let prefs = model.preferences
        guard workspaceObservers.isEmpty,
              prefs.media || prefs.shelf || prefs.timer.active else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            let observer = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    #if DIAGNOSTICS
                    if self.testPointer != nil { return }
                    #endif
                    if name == NSWorkspace.didActivateApplicationNotification,
                       self.model.preferences.tuckSpaces, self.needsSwipeInput,
                       app?.activationPolicy == .regular {
                        // macOS can consume Command-Tab before a key monitor sees it.
                        // Check timing only at selection, including Command release
                        // after holding the switcher open. Never inspect key contents.
                        func age(_ type: CGEventType) -> TimeInterval {
                            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
                        }
                        let click = min(age(.leftMouseDown), age(.rightMouseDown), age(.otherMouseDown))
                        self.applicationActivated(keyboardAge: min(age(.flagsChanged), age(.keyDown), age(.keyUp)),
                                                  clickAge: click)
                    } else {
                        self.workspaceChanged(space: name == NSWorkspace.activeSpaceDidChangeNotification)
                    }
                }
            }
            workspaceObservers.append(observer)
        }
    }

    private func updateSwipeMonitor() {
        guard model.preferences.tuckSpaces && needsSwipeInput else {
            if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }
            swipeMonitor = nil
            return
        }
        guard swipeMonitor == nil else { return }
        // An AppKit swipe is a fallback for devices which do not supply touch
        // frames. Keep regular scroll-wheel traffic and two-finger skips separate.
        swipeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .swipe) { [weak self] event in
            guard let self, !self.entered, event.deltaX != 0,
                  abs(event.deltaX) > abs(event.deltaY), !self.model.switchingSpace,
                  !self.justReturned else { return }
            self.spaceShortcut()
        }
    }

    // Avoid waking on every keystroke when no shortcut could change the UI.
    // Only use access already granted by macOS. Never read typed characters.
    func updateShortcuts() {
        updateSwipeMonitor()
        guard shortcutAccess, needsSwipeInput, model.preferences.media || model.preferences.shelf,
              model.preferences.tuckSpaces || watchingForSwitch else {
            if let shortcuts { NSEvent.removeMonitor(shortcuts) }
            shortcuts = nil
            return
        }
        guard shortcuts == nil else { return }
        shortcuts = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.suppressed else { return }
            #if DIAGNOSTICS
            if self.testPointer != nil { return }
            #endif
            if event.modifierFlags.contains(.control) && [123, 124].contains(event.keyCode) {
                self.spaceShortcut()
            } else if self.watchingForSwitch, TabSwitch.shortcut(event.keyCode, event.modifierFlags),
                      TabSwitch.supportsTabs(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") {
                self.switchContext()
            }
        }
    }

    // A single slide can produce multiple Space, activation and AppKit events.
    // Only passive notifications are filtered. A new touch or shortcut wins.
    private var justReturned: Bool {
        ProcessInfo.processInfo.systemUptime - lastSpaceReturn < 0.55
    }

    private func hideDuringSlide(animated: Bool = true, commandTab: Bool = false) {
        pendingActivation?.cancel()
        pendingReturn?.cancel()
        if !model.switchingSpace {
            drag = false
            swipe = Swipe()
            entered = false
            receivingFiles = false
            panel.ignoresMouseEvents = true
            let duration = commandTab ? Motion.commandTuckDuration : Motion.tuckDuration
            tuckEnds = ProcessInfo.processInfo.systemUptime + duration + 0.020
            model.beginSpaceSwipe(commandTab: commandTab)
        }
        // A transparent panel can still be part of the moving desktop. Once
        // the tuck is drawn, remove it from both Spaces, keeping its host alive.
        guard panel.isVisible else { return }
        let cutout = model.geometry.cutout
        guard animated, hitBounds.width > cutout.width || hitBounds.height > cutout.height else {
            pendingOrderOut?.cancel()
            pendingOrderOut = nil
            panel.orderOut(nil)
            return
        }
        guard pendingOrderOut == nil else { return }
        let remaining = max(0, tuckEnds - ProcessInfo.processInfo.systemUptime)
        pendingOrderOut = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) }
            catch { return }
            guard let self, self.valid, self.model.switchingSpace else { return }
            self.pendingOrderOut = nil
            self.panel.orderOut(nil)
        }
    }

    private func prepareReturn() {
        pendingOrderOut?.cancel()
        pendingOrderOut = nil
        // Playback can start on a hidden desktop before a host even exists.
        // Mount the collapsed shape first in that case, too.
        if host == nil && (model.track.playing || model.timer.active) { mount() }
        guard let host, !panel.isVisible else { return }
        panel.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
    }

    func spaceGesture(_ edge: SpaceSwipeDetector.Edge) {
        guard valid, !suppressed else { return }
        switch edge {
        case .began:
            guard model.preferences.tuckSpaces else { return }
            gestureHeld = true
            destination = .waitingForSpace
            hideDuringSlide()
            // Only a disconnected sensor should miss its final finger-up event.
            gestureGuard?.cancel()
            gestureGuard = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                self?.spaceGesture(.ended)
            }
        case .ended:
            guard gestureHeld else { return }
            gestureHeld = false
            gestureGuard?.cancel()
            scheduleReturn()
        }
    }

    private func spaceShortcut() {
        guard valid, !suppressed, model.preferences.tuckSpaces, !gestureHeld else { return }
        destination = .waitingForSpace
        hideDuringSlide()
        scheduleReturn()
    }

    func applicationActivated(keyboardAge: TimeInterval, clickAge: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        // macOS can coarsen keyboard timestamps by more than a second. They
        // indicate input order, not the exact start of a desktop transition.
        guard valid, !suppressed, model.preferences.tuckSpaces, !gestureHeld,
              !receivingFiles, !model.dropping, !drag,
              now - lastPointerPress > 0.25, keyboardAge < 1.6, keyboardAge < clickAge,
              model.state == .live || model.state == .timer || model.state == .open else {
            workspaceChanged(space: false)
            return
        }
        lastActivation = now
        destination = .application
        hideDuringSlide(commandTab: true)
        scheduleReturn()
    }

    func displayCheckStarted(_ check: Task<Void, Never>) {
        // Reuse LumaApp's window checks. A later presentation change can
        // replace a check even while the previous return is waiting for it.
        destinationCheck = check
        if valid && !suppressed && model.switchingSpace && !gestureHeld { scheduleReturn() }
    }

    func workspaceChanged(space: Bool) {
        guard valid, !suppressed, model.switchingSpace || !justReturned else { return }
        pendingActivation?.cancel()
        if model.switchingSpace {
            // macOS can announce a Space before activating its final window.
            // Restart the quiet interval on every event, in either order.
            if space { destination = .arrived }
            if !gestureHeld { scheduleReturn() }
        } else {
            lastActivation = ProcessInfo.processInfo.systemUptime
            model.appActivated(restoreTuck: false)
            guard model.tucked else { return }
            // A switcher can activate several apps before it reaches the
            // destination. Restore a previously tucked tab only once.
            pendingActivation = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(space ? Motion.desktopQuiet : Motion.appSwitchDelay)) } catch { return }
                await self?.destinationCheck?.value
                guard let self, !Task.isCancelled, self.valid, !self.suppressed, self.model.tucked,
                      !self.model.switchingSpace else { return }
                self.model.appActivated()
            }
        }
    }

    private func scheduleReturn() {
        pendingReturn?.cancel()
        // If a new destination arrived during the empty staging frame,
        // remove that surface too. Never cut off the outgoing tuck.
        if pendingOrderOut == nil && panel.isVisible { panel.orderOut(nil) }
        // A swipe waits for the actual Space change. An app can activate
        // on the same desktop, so it gets its own shorter fallback.
        let delay = max(destination.delay, tuckEnds - ProcessInfo.processInfo.systemUptime)
        pendingReturn = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            await self?.destinationCheck?.value
            guard let self, !Task.isCancelled, self.valid, !self.suppressed, self.model.switchingSpace,
                  !self.gestureHeld else { return }
            // Only after settling, commit the empty panel for two 60 Hz frames.
            self.prepareReturn()
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            guard !Task.isCancelled, self.valid, !self.suppressed, self.model.switchingSpace,
                  !self.gestureHeld else { return }
            self.lastSpaceReturn = ProcessInfo.processInfo.systemUptime
            self.model.finishSpaceSwipe()
            self.route()
        }
    }

    func switchContext() {
        guard watchingForSwitch else { return }
        pendingActivation?.cancel()
        drag = false
        swipe = Swipe()
        model.tuckForSwitch()
        route()
    }

    func contains(_ point: CGPoint) -> Bool {
        valid && !suppressed && hitBounds.contains(point) && path.contains(point)
    }

    @discardableResult
    func syncHitRegion(at location: CGPoint) -> Bool {
        // Warm the host on approach. Once mounted, only the live bounds need
        // further work unless the pointer was inside and owes us an exit.
        let frame = model.geometry.frame
        let local = CGPoint(x: location.x - frame.minX, y: frame.maxY - location.y)
        if host == nil && CGRect(origin: .zero, size: frame.size).contains(local) { mount() }
        if !entered && !hitBounds.contains(local) {
            #if DIAGNOSTICS
            if testRoutingOnly { panel.ignoresMouseEvents = true }
            #endif
            return false
        }
        let over = !model.switchingSpace && (model.canBrowse || model.state == .battery || model.state == .notice) &&
                   model.state != .hud && contains(local)
        if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
        return over
    }

    #if DIAGNOSTICS
    var testPointer: CGPoint?
    var testRoutingOnly = false
    #endif

    func route() {
        guard valid, !suppressed, !drag, !receivingFiles, !model.switchingSpace else { return }
        #if DIAGNOSTICS
        let over = syncHitRegion(at: testPointer ?? NSEvent.mouseLocation)
        if testRoutingOnly { return }
        #else
        let over = syncHitRegion(at: NSEvent.mouseLocation)
        #endif
        guard over != entered else { return }
        entered = over
        // A stationary pointer can cross an animated edge during a SwiftUI render pass.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.valid else { return }
            self.model.pointer(self.entered)
        }
    }

    func handle(_ event: NSEvent) -> NSEvent? {
        if event.type.isButtonDown { lastPointerPress = event.timestamp }
        if event.type == .leftMouseUp || event.type == .mouseMoved || event.type.isButtonDown { drag = false }
        route()
        guard event.window === panel, entered else {
            if event.type.isButtonDown { model.dismiss() }
            return event
        }
        switch event.type {
        case .leftMouseDown:
            if model.state == .live || model.state == .idle || model.state == .battery || model.state == .timer || model.state == .notice { model.expand(); return nil }
            drag = true
        case .scrollWheel:
            guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { break }
            if let delta = swipe.add(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                     phase: event.phase, time: event.timestamp) {
                model.navigate(delta)
                return nil
            }
        case .swipe:
            if event.deltaX != 0 && swipe.canSwipe(at: event.timestamp) {
                model.navigate(event.deltaX > 0 ? -1 : 1)
                return nil
            }
        default: break
        }
        return event
    }

    func close() {
        valid = false
        pendingOrderOut?.cancel()
        pendingActivation?.cancel()
        pendingReturn?.cancel()
        gestureGuard?.cancel()
        removeInput()
        model.invalidate()
        host?.unregisterDraggedTypes()
        host?.controller = nil
        host = nil
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }
}

struct Swipe {
    private var total: CGFloat = 0
    private var vertical: CGFloat = 0
    private var last: Double = -.infinity
    private var fired = false
    private var lastSkip: Double = -.infinity

    func canSwipe(at time: Double) -> Bool { time - lastSkip > 0.35 }
    mutating func add(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, time: Double) -> CGFloat? {
        if phase.contains(.began) || time - last > 0.22 {
            total = 0
            vertical = 0
            fired = false
        }
        last = time
        guard !fired, !phase.contains(.cancelled) else { return nil }
        total += x
        vertical += abs(y)
        guard abs(total) >= 34, abs(total) > vertical * 1.6 else { return nil }
        fired = true
        lastSkip = time
        return total > 0 ? 1 : -1
    }
}

private extension NSEvent.EventType {
    var isButtonDown: Bool { self == .leftMouseDown || self == .rightMouseDown || self == .otherMouseDown }
}
