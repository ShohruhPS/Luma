import SwiftUI

struct NotchView: View {
    @ObservedObject var model: IslandModel
    private var geometry: NotchGeometry { model.geometry }

    var body: some View {
        Surface(shape: model.shape, notify: { [weak model] in model?.onPath?($0) }) { frame in
            let layout = MediaLayout(frame, geometry)
            ZStack(alignment: .top) {
                // Keep the light behind both pages. The artwork spring can cross
                // zero more than once, so it must never mount or unmount the glow.
                if layout.open > 0, model.preferences.glow, model.track.cover != nil, !model.track.sourceOnly {
                    AlbumGlow(tint: model.track.tint, layout: layout, cutout: geometry.cutout,
                              leading: frame.bounds(in: CGRect(origin: .zero, size: NotchGeometry.canvas)).minX,
                              music: model.page == .music, expanded: model.state == .open)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
                switch model.state {
                case .idle, .live: Color.clear
                case .notice:
                    if let notice = model.notice {
                        ActivityCard(notice:notice,g:geometry).id(model.noticeID)
                            .transition(.opacity.animation(.easeOut(duration:0.1)))
                    }
                case .timer:
                    TimerWings(timer:model.timer,g:geometry).transition(.opacity.animation(.easeOut(duration:0.1)))
                case .battery:
                    BatteryHUDView(reading: model.battery, geometry: geometry)
                        .transition(.opacity.animation(.easeOut(duration: 0.1)))
                case .hud:
                    InlineHUD(value: model.hud, geometry: geometry)
                        .transition(.opacity.animation(.easeOut(duration: 0.10)))
                case .open:
                    ZStack(alignment: .bottom) {
                        switch model.page {
                        case .music: MusicPill(model: model)
                        case .timer: TimerPage(model:model,timer:model.timer)
                        case .earphones: EarphonePage(model:model,store:model.preferences.earphones)
                        case .drop: DropZones(model: model)
                        case .files: ShelfView(model: model, shelf: model.shelf)
                        }
                        if model.hasPages { ShelfPages(model: model) }
                    }
                        .transition(.asymmetric(
                            insertion: .identity,
                            removal: .modifier(active: Bloom(hidden: true), identity: Bloom(hidden: false))
                                .animation(.easeOut(duration: Motion.fade))))
                }
                // Keep the compact layers ready during a slide, with their
                // animations stopped at zero size. Never build them mid-reveal.
                if frame.mediaPresence > 0.001 || model.state == .live ||
                    (model.switchingSpace && model.track.playing && !model.timer.active) {
                    MovingMedia(track: model.track, layout: layout, visible: frame.mediaPresence > 0.001)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
            }
            .frame(width: NotchGeometry.canvas.width, height: NotchGeometry.canvas.height, alignment: .top)
        }
        .id(model.surfaceGeneration)
        .transition(.identity)
        .frame(width: NotchGeometry.canvas.width, height: NotchGeometry.canvas.height)
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
    }
}

private struct AlbumGlow: View {
    let tint: NSColor
    let layout: MediaLayout
    let cutout: CGSize
    let leading: CGFloat
    let music: Bool
    let expanded: Bool

    private static let falloff = Gradient(stops: [
        .init(color: .clear, location: 0), .init(color: .white.opacity(0.10), location: 0.2),
        .init(color: .white.opacity(0.50), location: 0.5), .init(color: .white.opacity(0.90), location: 0.8),
        .init(color: .white, location: 1)
    ])

    var body: some View {
        let radius: CGFloat = 94
        let diameter = 2 * radius
        let cameraLeft = (NotchGeometry.canvas.width - cutout.width) / 2
        let bottom = (radius + cutout.height + 1 - layout.glowCenter.y) / diameter
        let side = UnitPoint(x: (radius + cameraLeft - 48 - layout.glowCenter.x) / diameter,
                             y: bottom + 23 / diameter)
        let wall = (radius + leading + NotchGeometry.openEar - layout.glowCenter.x) / diameter
        let ink = Color(nsColor: tint)
        RadialGradient(stops: [.init(color: ink.opacity(0.41), location: 0),
                               .init(color: ink.opacity(0.28), location: 0.36),
                               .init(color: ink.opacity(0.06), location: 0.70),
                               .init(color: .clear, location: 1)],
                       center: .center, startRadius: 0, endRadius: radius)
            .animation(.easeInOut(duration: 0.35), value: tint)
            .frame(width: diameter, height: diameter)
            // Combine the light beside and below the camera. Only the cutout
            // itself stays black, with a rounded fade around its lower corner.
            .mask {
                ZStack {
                    RadialGradient(colors: [.white, .clear], center: side, startRadius: 4, endRadius: 48)
                    LinearGradient(gradient: Self.falloff, startPoint: .init(x: 0.5, y: bottom),
                                   endPoint: .init(x: 0.5, y: bottom + 42 / diameter))
                }
            }
            .mask {
                LinearGradient(gradient: Self.falloff, startPoint: .init(x: wall, y: 0.5),
                               endPoint: .init(x: wall + 21 / diameter, y: 0.5))
            }
            .opacity(music ? 1 : 0)
            .animation(.easeOut(duration: 0.14), value: music)
            // The rows leave first. Carry their light into the return spring,
            // including a reversal during the short pre-retraction interval.
            .opacity(expanded ? 1 : 0)
            .animation(.easeInOut(duration: expanded ? 0.14 : Motion.fade + 0.16), value: expanded)
            .opacity(layout.open)
            .position(layout.glowCenter)
    }
}

struct Bloom: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content.blur(radius: hidden ? 8 : 0)
            .scaleEffect(hidden ? 0.88 : 1, anchor: .top)
            .opacity(hidden ? 0 : 1)
    }
}

// The outline is sampled from the interpolated shape, including overshoot and recoil.
// Painting, clipping and pointer routing all consume this same path.
private struct Surface<Content: View>: View, Animatable {
    var shape: NotchShape
    let notify: (Path) -> Void
    @ViewBuilder var content: (NotchShape) -> Content
    var animatableData: NotchShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    var body: some View {
        let rect = CGRect(origin: .zero, size: NotchGeometry.canvas)
        let path = shape.path(in: rect)
        let open = shape.openness > 0.001 ? min(1, shape.openness) : 0
        let idle = shape.size.width <= shape.hardware.width + 0.02 &&
                   shape.size.height <= shape.hardware.height + 0.02 && shape.mediaPresence <= 0.001
        ZStack {
            path.fill(idle ? Color.clear : Color.black)
                .shadow(color: .black.opacity(0.45 * open), radius: 22 * open, y: 8 * open)
            content(shape).offset(x: shape.stretch * 0.35).clipShape(path)
            if open > 0 {
                path.stroke(.white.opacity(0.08 * open), lineWidth: 1)
                    .clipShape(path).allowsHitTesting(false)
            }
        }
        .background(OutlineReceiver(path: path, notify: notify).allowsHitTesting(false))
    }
}

private struct OutlineReceiver: NSViewRepresentable {
    var path: Path
    var notify: (Path) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) { notify(path) }
}

private struct MusicPill: View {
    @ObservedObject var model: IslandModel
    @ViewState private var revealed = false
    var body: some View {
        let g = model.geometry
        let track = model.track
        VStack(spacing: 0) {
            Spacer(minLength: g.cutout.height + 4)
            HStack(spacing: 12) {
                // Leave slots for the two persistent elements above the fading rows.
                Color.clear.frame(width: MediaLayout.coverSize)
                VStack(alignment: .leading, spacing: 3) {
                    FadingLine(text: track.title.isEmpty ? "Not Playing" : track.title, size: 13.5, weight: .semibold)
                    if !track.artist.isEmpty {
                        FadingLine(text: track.artist, size: 12, weight: .regular).opacity(0.6)
                    }
                }
                Color.clear.frame(width: MediaLayout.barsSize)
            }
            .frame(height: 54)
            .modifier(Bloom(hidden: !revealed))
            .animation(Motion.expand.delay(0.030), value: revealed)
            if track.sourceOnly {
                Button { track.openSource() } label: {
                    Label("Open " + track.title,systemImage:"arrow.up.forward.app")
                        .lineLimit(1).padding(.horizontal,14).padding(.vertical,7)
                        .background(.white.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain).frame(height:68)
                    .modifier(Bloom(hidden:!revealed)).animation(Motion.expand.delay(0.05),value:revealed)
            } else {
                Scrubber(track: track, seek: model.media.seek)
                    .frame(height: 20).padding(.top, 10)
                    .modifier(Bloom(hidden: !revealed))
                    .animation(Motion.expand.delay(0.048), value: revealed)
                HStack(spacing: 22) {
                    Transport(symbol: "backward.fill", label: "Previous track", size: 16) {
                        model.skip(next: false)
                    }
                    Transport(symbol: track.playing ? "pause.fill" : "play.fill",
                              label: track.playing ? "Pause" : "Play", size: 22) { model.media.send(.toggle) }
                    Transport(symbol: "forward.fill", label: "Next track", size: 16) {
                        model.skip(next: true)
                    }
                }
                .frame(height: 30).padding(.top, 8)
                .modifier(Bloom(hidden: !revealed))
                .animation(Motion.expand.delay(0.066), value: revealed)
            }
        }
        .onAppear { revealed = true }
        .padding(.horizontal, MediaLayout.inset)
        .padding(.bottom, 14)
        .frame(width: g.open.width, height: g.open.height)
        .overlay(alignment:.bottomTrailing) {
            if model.preferences.headphones {
                EarphoneButton(model:model)
                    .frame(width:30,height:30)
                    .padding(.trailing,26).padding(.bottom,14)
                    .modifier(Bloom(hidden:!revealed))
                    .animation(Motion.expand.delay(0.07),value:revealed)
            }
        }
        .overlay(alignment:.bottomLeading) {
            Button { model.select(.timer) } label: {
                Image(systemName:"timer").font(.system(size:15,weight:.medium))
                    .foregroundStyle(model.timer.active ? Color.orange : .white.opacity(0.62))
                    .frame(width:30,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Timer").help("Timer")
                .padding(.leading,26).padding(.bottom,14).modifier(Bloom(hidden:!revealed))
                .animation(Motion.expand.delay(0.07),value:revealed)
        }
        .foregroundStyle(.white)
    }
}

private struct FadingLine: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    @ViewState private var ideal: CGFloat = 0
    var body: some View {
        Text(text).font(.system(size: size, weight: weight)).lineLimit(1).fixedSize()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { ideal = $0 }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .mask {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Color.white
                        if ideal > proxy.size.width {
                            LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 20)
                        }
                    }
                }
            }
    }
}

// Same view identity and same four Core Animation layers from wing to player.
// The animated shape supplies the presentation values even during reversals.
private struct MovingMedia: View {
    let track: Track
    let layout: MediaLayout
    let visible: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Cover(track: track, side: layout.side, radius: layout.radius)
                .position(layout.cover)
            Equalizer(track: track, visible: visible)
                .scaleEffect(x: layout.scaleX, y: layout.scaleY)
                .position(layout.bars)
        }
        .frame(width: NotchGeometry.canvas.width, height: NotchGeometry.canvas.height)
    }
}

private struct Cover: View {
    let track: Track
    let side: CGFloat
    let radius: CGFloat
    var body: some View {
        Group {
            if let art = track.cover {
                Image(decorative: art, scale: 2).resizable().interpolation(.high).scaledToFill()
            } else {
                LinearGradient(colors: [.white.opacity(0.27), .white.opacity(0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Image(systemName: "music.note").font(.system(size: max(1, side*0.5))).foregroundStyle(.white) }
            }
        }
        .frame(width: max(0.01, side), height: max(0.01, side))
        .opacity(side > 0.01 ? 1 : 0)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct Transport: View {
    let symbol: String
    let label: String
    let size: CGFloat
    let action: () -> Void
    @ViewState private var over = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.10), value: symbol)
                .frame(width: 38, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(TransportStyle(over: over))
        .onHover { over = $0 }
        .accessibilityLabel(label)
    }
}

private struct TransportStyle: ButtonStyle {
    var over: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.90 : (over ? 1.08 : 1))
            .animation(Motion.hover, value: over)
            .animation(.spring(response: 0.20, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

private struct Scrubber: View {
    let track: Track
    let seek: (Double) -> Void
    @ViewState private var drag: Double?
    @ViewState private var over = false

    var body: some View {
        let clock = PlaybackClock(track)
        TimelineView(PlaybackTicks(clock: clock, dragging: drag != nil)) { time in
            let position = drag ?? clock.position(at: time.date)
            let elapsed = stamp(position)
            HStack(spacing: 8) {
                Text(track.title.isEmpty ? "–:––" : elapsed)
                GeometryReader { proxy in
                    PlaybackMeter(clock: clock, drag: drag)
                        .equatable()
                        .allowsHitTesting(false)
                        .frame(height: over || drag != nil ? 6 : 3.5)
                        .animation(Motion.hover, value: over || drag != nil)
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                        .onHover { over = $0 }
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { event in
                                drag = track.duration * min(1, max(0, event.location.x / max(1, proxy.size.width)))
                            }.onEnded { _ in
                                if let drag { seek(drag) }
                                drag = nil
                            })
                        .allowsHitTesting(track.duration > 0)
                }
                Text(track.duration > 0 ? "−" + stamp(track.duration-position) : (track.title.isEmpty ? "–:––" : "LIVE"))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.white.opacity(0.45))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(elapsed)
            .accessibilityAdjustableAction { direction in
                seek((drag ?? clock.position(at: Date())) + (direction == .increment ? 5 : -5))
            }
        }
    }
    private func stamp(_ value: Double) -> String {
        let seconds = Int(max(0,value))
        return String(format: "%d:%02d", seconds/60, seconds%60)
    }
}

// Only wake SwiftUI when an elapsed or remaining seconds label changes.
private struct PlaybackTicks: TimelineSchedule {
    let clock: PlaybackClock
    let dragging: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        AnySequence(sequence(first: startDate) { date in
            guard !dragging, clock.rate > 0 else { return nil }
            let position = clock.position(at: date)
            let remaining = clock.duration - position
            guard remaining > 0.001 else { return nil }
            let next = position.rounded(.down) + 1 - position
            let left = remaining - remaining.rounded(.down)
            let delta = min(next, left > 0.001 ? left : 1, remaining)
            return date.addingTimeInterval((delta + 0.001) / clock.rate)
        })
    }
}

// The compositor advances the fill continuously between transport changes.
private struct PlaybackMeter: NSViewRepresentable, Equatable {
    let clock: PlaybackClock
    let drag: Double?

    func makeNSView(context: Context) -> Rail { Rail() }
    func updateNSView(_ view: Rail, context: Context) {
        view.meter = self
        view.needsLayout = true
    }

    final class Rail: NSView {
        var meter: PlaybackMeter?
        private let fill = CALayer()
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
            layer?.masksToBounds = true
            fill.backgroundColor = NSColor.white.cgColor
            fill.anchorPoint = .zero
            layer?.addSublayer(fill)
        }
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            guard let meter else { return }
            let clock = meter.clock
            let position = meter.drag ?? clock.position(at: Date())
            let fraction = clock.duration > 0 ? min(1, max(0, position / clock.duration)) : 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            layer?.cornerRadius = bounds.height / 2
            fill.cornerRadius = bounds.height / 2
            fill.bounds.size = CGSize(width: bounds.width * fraction, height: bounds.height)
            fill.removeAnimation(forKey: "progress")
            if meter.drag == nil, clock.rate > 0, clock.duration > position {
                let progress = CABasicAnimation(keyPath: "bounds.size.width")
                progress.fromValue = fill.bounds.width
                progress.toValue = bounds.width
                progress.duration = (clock.duration - position) / clock.rate
                progress.timingFunction = CAMediaTimingFunction(name: .linear)
                progress.fillMode = .forwards
                progress.isRemovedOnCompletion = false
                fill.add(progress, forKey: "progress")
            }
        }
    }
}

private struct Meter: View {
    let level: Double
    let height: CGFloat
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.white.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white).frame(width: proxy.size.width * max(0, min(1, level)))
                }
        }.frame(height: height)
    }
}

// Swap the small AppKit image directly. The surrounding spring transforms
// the view without cross-rendering two symbol representations.
private struct HUDGlyph: NSViewRepresentable {
    let value: HUDValue

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.contentTintColor = .white
        view.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        let symbol: String
        switch value.kind {
        case .brightness: symbol = "sun.max.fill"
        case .volume:
            switch value.level {
            case ...0: symbol = "speaker.slash.fill"
            case ..<0.34: symbol = "speaker.wave.1.fill"
            case ..<0.75: symbol = "speaker.wave.2.fill"
            default: symbol = "speaker.wave.3.fill"
            }
        }
        if view.identifier?.rawValue != symbol {
            view.identifier = NSUserInterfaceItemIdentifier(symbol)
            view.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
    }
}

private struct InlineHUD: View {
    let value: HUDValue
    let geometry: NotchGeometry
    @ViewState private var appeared = false
    var body: some View {
        let wing = (geometry.hudWidth - geometry.cutout.width) / 2
        HStack(spacing: 0) {
            HUDGlyph(value: value)
                .frame(width: 22, height: 20)
                .scaleEffect(appeared ? 0.95 + 0.10 * value.level : 0.78)
                .animation(Motion.hover, value: appeared)
                .animation(Motion.limit, value: value.level)
                .frame(width: wing)
            Color.clear.frame(width: geometry.cutout.width)
            Meter(level: appeared ? value.level : 0, height: 4.5)
                .frame(width: max(0, wing-16)).padding(.trailing, 4).frame(width: wing)
                .animation(Motion.hover, value: appeared)
                .animation(Motion.hover, value: value.level)
        }
        .frame(height: geometry.cutout.height)
        .onAppear { appeared = true }
    }
}

// Discrete Core Animation keyframes run in the compositor. No display callback or audio input.
private struct Equalizer: View {
    let track: Track
    let visible: Bool
    var body: some View {
        Bars(color: track.tint, playing: visible && track.playing).equatable().frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }

    private struct Bars: NSViewRepresentable, Equatable {
        let color: NSColor
        let playing: Bool
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.wantsLayer = true
            for i in 0..<4 {
                let bar = CALayer()
                bar.bounds = CGRect(x: 0, y: 0, width: 2.25, height: 12)
                bar.position = CGPoint(x: 1.5 + 3.65 * CGFloat(i), y: 7)
                bar.cornerRadius = 1.125
                view.layer?.addSublayer(bar)
            }
            return view
        }
        static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
            nsView.layer?.sublayers?.forEach { $0.removeAnimation(forKey: "wave") }
        }
        func updateNSView(_ nsView: NSView, context: Context) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let ink = color.cgColor
            for (i, bar) in (nsView.layer?.sublayers ?? []).enumerated() {
                bar.backgroundColor = ink
                bar.bounds.size.height = playing ? [6, 11, 8, 5][i] : 3
                if playing && bar.animation(forKey: "wave") == nil {
                    let wave = CAKeyframeAnimation(keyPath: "bounds.size.height")
                    let samples = [4,6,9,7,5,8,12,9,6,4,3,5,7,6,4,3]
                    wave.values = samples.indices.map { samples[($0+i*5) % samples.count] }
                    wave.duration = 1.45 + Double(i)*0.09
                    wave.calculationMode = .discrete
                    wave.repeatCount = .infinity
                    bar.add(wave, forKey: "wave")
                } else if !playing { bar.removeAnimation(forKey: "wave") }
            }
        }
    }
}

// Use the property wrapper directly on Command Line Tools SDKs without SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>
