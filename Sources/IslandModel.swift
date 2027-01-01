import SwiftUI

enum Motion {
    // Persistent springs retarget the same Animatable values and carry their current velocity.
    static let expand = Animation.spring(response: 0.36, dampingFraction: 0.68, blendDuration: 0.04)
    static let collapse = Animation.spring(response: 0.32, dampingFraction: 0.78, blendDuration: 0.04)
    static let hover = Animation.spring(response: 0.28, dampingFraction: 0.66, blendDuration: 0.04)
    static let limit = Animation.spring(response: 0.25, dampingFraction: 0.55)
    // Keep the first few frames legible, then ease flush without any rebound.
    static let tuckDuration = 0.130
    // A keyboard switch has no finger movement to lead the eye. Let both
    // wings ease into the pull before accelerating toward the camera.
    static let commandTuckDuration = 0.21
    static let commandTuck = Animation.timingCurve(0.32, 0.04, 0.32, 1, duration: commandTuckDuration)
    // Finger lift can precede the Space notification by nearly a second.
    // Finger lift and arrival may occur in either order. Only a cancelled
    // gesture or a missing notification uses the full fallback.
    static let desktopQuiet = 0.24
    // A notification belonging to the previous Space can arrive as a new
    // swipe lifts. Don't let that shortcut the next desktop's slide.
    static let minimumAfterLift = 0.49
    static let desktopFallback = 1.30
    static let appSwitchDelay = 0.42
    static let tuck = Animation.timingCurve(0.24, 0.30, 0.34, 1, duration: tuckDuration)
    // A Space reveal starts at rest. One monotonic curve keeps the wings
    // moving together through the midpoint, without the hover rebound.
    static let reveal = Animation.timingCurve(0.25, 0.16, 0.34, 1, duration: 0.21)
    // Crossing a growing wing mid-reveal carries current velocity without rebound.
    static let revealBlend = Animation.spring(response: 0.16, dampingFraction: 0.96, blendDuration: 0.04)
    static let fade = 0.10
    static let grace = 0.18
}

@MainActor
final class IslandModel: ObservableObject {
    let geometry: NotchGeometry
    let preferences: Preferences
    let media: MediaController
    let shelf: ShelfManager
    @Published private(set) var page: IslandPage = .music
    @Published private(set) var zone: ShelfZone?
    @Published private(set) var battery = BatteryReading(pluggedIn: false, percent: 0)
    var dropping: Bool { state == .open && page == .drop }
    var timer: Countdown { preferences.timer }
    @Published private(set) var notice: Notice?
    private(set) var noticeID = 0
    private var pendingMeeting: (title: String, start: Date)?
    private var pendingFocus: (notice: Notice, expires: ContinuousClock.Instant)?
    var canBrowse: Bool { timer.active || preferences.headphones || preferences.media || (preferences.shelf && shelf.hasItems) }
    var hasPages: Bool { state == .open && (page == .music || page == .files) && preferences.media && shelf.hasItems && track.playing }
    @Published private(set) var state = IslandState.idle
    @Published private(set) var shape: NotchShape
    private(set) var track = Track()
    private var displayedClock: PlaybackClock?
    @Published private(set) var hud = HUDValue(kind: .volume, level: 0)
    private(set) var inside = false
    private(set) var tucked = false
    private(set) var switchingSpace = false
    private var pendingFinish = false
    private(set) var needsSurfaceReset = false
    private(set) var surfaceGeneration = 0
    private var lastTitle = ""
    private var lastArtist = ""
    private var dismissal: Task<Void, Never>?
    private var retraction: Task<Void, Never>?
    private var recoil: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var lastLimit = -Double.infinity
    var prepareSurface: (() -> Void)?
    var onPresentationChange: (() -> Void)?
    var onPath: ((Path) -> Void)?
    #if DIAGNOSTICS
    private(set) var feedbackLog: [NSHapticFeedbackManager.FeedbackPattern] = []
    var simulateFeedback = false
    #endif

    init(_ geometry: NotchGeometry, _ preferences: Preferences, _ media: MediaController, _ shelf: ShelfManager) {
        self.shelf = shelf
        self.geometry = geometry
        self.preferences = preferences
        self.media = media
        let initial: IslandState = preferences.timer.active ? .timer : .idle
        shape = NotchShape(size:geometry.size(initial,hovering:false),stretch:0,openness:0,hardware:geometry.cutout)
        state = initial
    }

    private var closed: IslandState {
        if timer.active { return .timer }
        return !tucked && track.playing && !track.title.isEmpty ? .live : .idle
    }

    private func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        guard preferences.haptics else { return }
        #if DIAGNOSTICS
        feedbackLog.append(pattern)
        if simulateFeedback { return }
        #endif
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    func update(_ value: Track) {
        // Ignore timing, artwork, pause/resume and brief empty adapter packets.
        // Some players deliver the artist separately after the title.
        if !value.title.isEmpty {
            let changedTitle = lastTitle != value.title
            let changedArtist = !lastArtist.isEmpty && !value.artist.isEmpty && lastArtist != value.artist
            if changedTitle || changedArtist { tucked = false }
            if changedTitle || !value.artist.isEmpty { lastArtist = value.artist }
            lastTitle = value.title
        }
        // Compare with the last clock sent to the view so small errors cannot
        // accumulate. Always keep the latest packet for the next expansion.
        let playerOpen = state == .open && page == .music
        let paused = track.playing && !value.playing
        let mediaVisible = state == .live || playerOpen
        let pageCountChanged = state == .open && page == .files && track.playing != value.playing
        if !switchingSpace && (pageCountChanged || (mediaVisible && (
            track.playing != value.playing || track.cover !== value.cover ||
            track.tint != value.tint || track.title != value.title || track.artist != value.artist ||
            track.sourceOnly != value.sourceOnly || track.sourceID != value.sourceID ||
            (playerOpen && (displayedClock ?? PlaybackClock(track)).needsUpdate(value))))) {
            displayedClock = playerOpen ? PlaybackClock(value) : nil
            objectWillChange.send()
        }
        track = value
        if playerOpen && paused && shelf.hasItems { select(.files) }
        guard !switchingSpace, state != .hud, state != .notice, state != .battery, state != .open, state != closed else { return }
        move(to: closed)
    }

    func beginSpaceSwipe(commandTab: Bool = false) {
        guard !switchingSpace else { return }
        let interruptedPlayer = state == .open || retraction != nil || shape.openness > 0
        switchingSpace = true
        inside = false
        tucked = false
        cancelMotion()
        zone = nil
        notice = nil
        state = .idle
        // Pull the art and bars into the cutout in the first few frames of the slide.
        morph(animation: commandTab ? Motion.commandTuck : Motion.tuck)
        // The compact surface can stay mounted. Only a player interrupted
        // mid-flight can leave an old expansion spring that needs discarding.
        // Defer the rebuild until the controller confirms the panel is off screen.
        if interruptedPlayer { needsSurfaceReset = true }
    }

    func resetInterruptedSurface(force: Bool = false) {
        guard needsSurfaceReset || force else { return }
        needsSurfaceReset = false
        // Discard any older spring that was interrupted mid-opening while hidden.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            surfaceGeneration &+= 1
            shape = NotchShape(size: geometry.cutout, stretch: 0, openness: 0,
                               hardware: geometry.cutout)
        }
    }

    func finishSpaceSwipe() {
        guard switchingSpace else { return }
        switchingSpace = false
        if pendingFinish {
            timerChanged(true)
            return
        }
        state = closed
        if state == .live || state == .timer { morph(animation: Motion.reveal) }
        else { onPresentationChange?() }
        flushPendingAlerts()
    }

    func tuckForSwitch() {
        guard preferences.tuckTabs, preferences.media, !tucked, !timer.active,
              state == .open || state == .live || track.playing else { return }
        tucked = true
        if state == .live || state == .open {
            cancelMotion()
            state = .idle
            morph(animation: Motion.tuck)
        }
    }

    func appActivated(restoreTuck: Bool = true) {
        guard !switchingSpace, !dropping else { return }
        if tucked && restoreTuck {
            tucked = false
            if state == .idle && closed == .live {
                state = .live
                morph(animation: Motion.reveal)
            }
        }
        if !inside { dismiss() }
    }

    func pointer(_ over: Bool, reveal: Bool = false, blendReveal: Bool = false) {
        guard !switchingSpace, inside != over else { return }
        inside = over
        dismissal?.cancel()
        // Keep a device alert clickable while its connection card is visible.
        if state == .notice, case .device = notice { return }
        if (state == .battery || state == .notice) && over {
            timeout?.cancel()
            state = closed
            if !canBrowse { morph(animation: Motion.collapse) }
            flushPendingAlerts()
        }
        guard state != .hud, !dropping, canBrowse || state == .open else { return }
        if state == .open {
            if !over {
                dismissal = after(preferences.minimizeDelay) { model in
                    if !model.inside { model.dismiss() }
                }
            }
            return
        }
        if over {
            tap()
            if tucked {
                tucked = false
                state = closed
            }
        }
        let openAnimation = blendReveal ? Motion.revealBlend : (reveal ? Motion.reveal : Motion.hover)
        if retraction == nil { morph(animation: over ? openAnimation : Motion.collapse) }
    }

    func expand(fromPointer: Bool = false) {
        guard canBrowse, !switchingSpace, state == .idle || state == .live || state == .battery || state == .timer || state == .notice else { return }
        timeout?.cancel()
        // Commit a real press before a queued hover update or app activation.
        if fromPointer { inside = true }
        if state == .notice, case .device(let device) = notice, preferences.headphones {
            preferences.earphones.prefer(device)
            page = .earphones
        } else if timer.active { page = .timer }
        else if shelf.hasItems && (!preferences.media || !track.playing) { page = .files }
        else { page = preferences.media ? .music : .earphones }
        tucked = false
        // Leave expansion feedback to macOS, including silent tap-to-click.
        move(to: .open)
    }

    func dismiss() {
        guard state == .open else { return }
        move(to: closed)
    }

    func timerChanged(_ finished: Bool) {
        pendingFinish = finished && (switchingSpace || dropping || (state == .open && page == .files))
        guard !switchingSpace, !pendingFinish else { return }
        if finished {
            if state == .open { dismiss() }
            present(.finished)
        } else if state != .open && state != .hud && state != .notice && state != .battery {
            if state != closed { move(to: closed) }
        }
    }
    func present(_ value: Notice) {
        if case .focus = value {
            pendingFocus = nil
            guard preferences.focus else { return }
        }
        guard !switchingSpace, state != .open,
              value == .finished || (state != .hud && state != .battery) else {
            switch value {
            case .meeting(let title, let start) where preferences.meetings && start > Date():
                pendingMeeting = (title, start)
            case .focus:
                // Only the most recent change matters after a brief interruption.
                pendingFocus = (value, .now.advanced(by: .seconds(4)))
            default: break
            }
            return
        }
        if case .meeting = value { pendingMeeting = nil }
        noticeID &+= 1
        notice = value
        tap(value == .finished ? .generic : .alignment)
        if state != .notice { move(to: .notice) }
        timeout?.cancel()
        timeout = after(3.1) { $0.move(to: $0.closed) }
    }
    private func flushPendingAlerts() {
        guard !switchingSpace, state == .idle || state == .live || state == .timer else { return }
        if let pending = pendingMeeting {
            pendingMeeting = nil
            if preferences.meetings, pending.start > Date() {
                present(.meeting(pending.title, pending.start))
                return
            }
        }
        if let pending = pendingFocus {
            pendingFocus = nil
            if pending.expires > .now { present(pending.notice) }
        }
    }
    func updateDevice(_ device: Headset) {
        guard state == .notice, case .device(let previous) = notice, previous.connected,
              previous.name == device.name,
              previous.address.isEmpty || previous.address == device.address else { return }
        withAnimation(Motion.hover) { notice = .device(device) }
    }
    func clearDisabledAlerts() {
        if !preferences.meetings { pendingMeeting = nil }
        if !preferences.focus { pendingFocus = nil }
        if state == .open && page == .earphones && !preferences.headphones { dismiss() }
        objectWillChange.send()
        guard state == .notice else { return }
        switch notice {
        case .device where !preferences.headphones, .focus where !preferences.focus, .meeting where !preferences.meetings:
            timeout?.cancel()
            move(to: closed)
        default: break
        }
    }
    func power(_ reading: BatteryReading, alert: BatteryReading.Alert?) {
        guard preferences.battery, !switchingSpace, !inside, state != .open, state != .hud else { return }
        if state == .battery { battery = reading }
        guard let alert else { return }
        battery = reading
        tap(alert == .connected ? .generic : .alignment)
        timeout?.cancel()
        if state != .battery { move(to: .battery) }
        timeout = after(2.5) { $0.move(to: $0.closed) }
    }

    func cancelPower() {
        guard state == .battery else { return }
        timeout?.cancel()
        move(to: closed)
    }

    func cancelHUD() {
        guard state == .hud else { return }
        timeout?.cancel()
        move(to: closed)
    }

    func target(_ next: ShelfZone?) {
        guard preferences.shelf, !switchingSpace else { return }
        let entering = !dropping
        if entering {
            cancelMotion()
            inside = false
            page = .drop
            tap()
            if state == .open { morph(animation: Motion.expand) }
            else { move(to: .open) }
        }
        if next != zone {
            zone = next
            if !entering && next != nil { tap() }
        }
    }

    func cancelDrop() {
        guard dropping else { return }
        zone = nil
        dismiss()
    }

    func drop(_ urls: [URL]) -> Bool {
        guard dropping, let zone, urls.contains(where: \.isFileURL) else { return false }
        self.zone = nil
        if zone == .airDrop {
            dismiss()
            return shelf.airDrop(urls)
        }
        shelf.add(urls)
        select(.files)
        return true
    }

    func select(_ next: IslandPage) {
        guard state == .open, page != next, next != .drop,
              next == .files ? shelf.hasItems :
                (next == .earphones ? preferences.headphones : (next == .timer || preferences.media)) else { return }
        withAnimation(Motion.hover) { page = next }
        morph(animation: Motion.hover)
    }

    func removeFile(_ url: URL) {
        shelf.remove(url)
        if !shelf.hasItems { clearFiles() }
    }

    func clearFiles() {
        shelf.clear()
        if preferences.media && track.playing { select(.music) }
        else { dismiss() }
    }

    func shareShelf() {
        if shelf.airDrop(shelf.urls) { dismiss() }
        else { NSSound.beep() }
    }

    func navigate(_ direction: CGFloat) {
        if page == .timer && state == .open { return }
        if page == .earphones && state == .open {
            preferences.earphones.cycle(direction < 0 ? 1 : -1)
            return
        }
        if hasPages {
            select(direction < 0 ? .files : .music)
        } else if state != .open || page == .music {
            skip(next: direction < 0, direction: direction)
        }
    }

    func show(_ value: HUDValue) {
        guard !switchingSpace, !dropping else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let changed = state != .hud || value.kind != hud.kind || value.edge != hud.edge
        hud = value
        if state != .hud { move(to: .hud) }
        if value.edge != 0 && (changed || now - lastLimit >= 0.11) {
            // Hardware and key notifications can report the same boundary together.
            lastLimit = now
            tap(.generic)
            if retraction == nil { pulse(5 * value.edge, animation: Motion.limit) }
        }
        timeout?.cancel()
        timeout = after(1.2) { $0.move(to: $0.closed) }
    }

    func skip(next: Bool, direction: CGFloat? = nil) {
        guard !track.sourceOnly, state == .open || state == .live else { return }
        tap()
        pulse((direction ?? (next ? 1 : -1)) * 11, animation: Motion.hover)
        media.send(next ? .next : .previous)
    }

    private func pulse(_ offset: CGFloat, animation: Animation) {
        recoil?.cancel()
        withAnimation(animation) { shape.stretch = offset }
        recoil = after(0.095) { model in
            withAnimation(animation) { model.shape.stretch = 0 }
        }
    }

    private func move(to destination: IslandState) {
        dismissal?.cancel()
        recoil?.cancel()
        if state == .notice && destination != .notice { notice = nil }
        let wasOpen = state == .open
        state = destination
        defer {
            if pendingFinish && destination == closed { timerChanged(true) }
            else if !wasOpen { flushPendingAlerts() }
        }
        if wasOpen {
            // Let the rows disappear first. A click during the fade cancels this
            // task instead of leaving a delayed animation that can fire later.
            retraction = after(Motion.fade) { model in
                model.retraction = nil
                model.morph(animation: Motion.collapse)
                if model.state == .hud && model.hud.edge != 0 {
                    model.pulse(5 * model.hud.edge, animation: Motion.limit)
                }
                model.flushPendingAlerts()
            }
        } else if destination == .open {
            retraction?.cancel()
            retraction = nil
            morph(animation: Motion.expand)
        } else if retraction == nil {
            morph(animation: destination == .hud || destination == .battery || destination == .notice ? Motion.expand : Motion.collapse)
        }
    }

    private func morph(animation: Animation) {
        displayedClock = state == .open && page == .music ? PlaybackClock(track) : nil
        if state != .idle || inside { prepareSurface?() }
        let size = geometry.size(state, hovering: inside && canBrowse && !tucked)
        let target = NotchShape(size: size, stretch: 0, openness: state == .open ? 1 : 0,
                                mediaPresence: state == .live || (state == .open && page == .music) ? 1 : 0,
                                hardware: geometry.cutout)
        if shape.animatableData != target.animatableData {
            withAnimation(animation) { shape = target }
        }
        onPresentationChange?()
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (IslandModel) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            if let self, !Task.isCancelled { action(self) }
        }
    }

    private func cancelMotion() {
        [dismissal, retraction, recoil, timeout].forEach { $0?.cancel() }
        retraction = nil
    }

    func invalidate() {
        cancelMotion()
        prepareSurface = nil
        onPresentationChange = nil
        onPath = nil
    }
}
