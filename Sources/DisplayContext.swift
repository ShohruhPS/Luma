import AppKit
import SwiftUI

// Only consulted during a pending return. Window bounds can already match
// their final positions while the compositor is still sliding the desktop.
@MainActor
struct SpaceAnimation {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Query = @convention(c) (Int32, CFString) -> Bool
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL)
    private static let query: Query? = {
        guard let library,
              let symbol = dlsym(library, "SLSManagedDisplayIsAnimating") else { return nil }
        return unsafeBitCast(symbol, to: Query.self)
    }()
    private static let connection: Connection? = {
        guard let library,
              let symbol = dlsym(library, "SLSMainConnectionID") else { return nil }
        return unsafeBitCast(symbol, to: Connection.self)
    }()
    private let uuid: CFString?

    init(_ display: CGDirectDisplayID) {
        uuid = CGDisplayCreateUUIDFromDisplayID(display).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) }
    }

    func inProgress() -> Bool {
        guard let query = Self.query, let connection = Self.connection, let uuid else { return false }
        return query(connection(), uuid)
    }
}

// Query only on desktop, foreground-app, presentation and display changes.
// CG window geometry is in global points with a top-left origin.
@MainActor
enum FullScreenContext {
    nonisolated static func covers(_ window: CGRect, display: CGRect, cutout: CGFloat, presenting: Bool) -> Bool {
        let inset = window.minY - display.minY
        let atTop = abs(inset) <= 1 || (presenting && abs(inset - cutout) < 0.5)
        return atTop && abs(display.minX - window.minX) <= 1 &&
            abs(display.maxX - window.maxX) <= 1 && abs(display.maxY - window.maxY) <= 1
    }

    static func displays(_ screens: [NotchGeometry]) -> Set<CGDirectDisplayID> {
        guard let front = NSWorkspace.shared.frontmostApplication else { return [] }
        return scan(screens, pid: front.processIdentifier, presenting: presenting)
    }

    // A WindowServer query can block for a frame during a Space transition.
    // Copy only the inputs on the main actor, and discard stale results.
    static func sample(_ screens: [NotchGeometry]) async -> Set<CGDirectDisplayID>? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let mode = presenting
        let result = await Task.detached(priority: .utility) {
            scan(screens, pid: pid, presenting: mode)
        }.value
        guard !Task.isCancelled, pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              mode == presenting else { return nil }
        return result
    }

    private static var presenting: Bool {
        let options = NSApp.currentSystemPresentationOptions
        return options.contains(.fullScreen) || options.contains(.hideMenuBar)
    }

    nonisolated private static func scan(_ screens: [NotchGeometry], pid: pid_t,
                                         presenting: Bool) -> Set<CGDirectDisplayID> {
        guard !screens.isEmpty, pid != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID) as? [NSDictionary] else { return [] }
        let frames = windows.lazy.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? Int32 == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
        return Set(screens.compactMap { screen in
            let display = CGDisplayBounds(screen.id)
            return frames.contains { covers($0, display: display, cutout: screen.cutout.height, presenting: presenting) }
                ? screen.id : nil
        })
    }
}

// An isolated, click-through surface contains only status symbols. Never attempt to
// cover the secure login window or put playback information on that screen.
@MainActor
final class SessionPulse {
    private var panel: NSPanel?
    #if DIAGNOSTICS
    var previewView: NSView? { panel?.contentView }
    #endif
    private var removal: Task<Void, Never>?
    var active: Bool { panel != nil }
    var onEnd: (() -> Void)?
    func show(locked: Bool, on screen: NotchGeometry) {
        clear()
        let window = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        window.level = .mainMenu + 4
        let view = NSHostingView(rootView: SessionSymbol(locked: locked, geometry: screen))
        view.sizingOptions = []
        window.contentView = view
        window.orderFrontRegardless()
        panel = window
        removal = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(1240)) } catch { return }
            self?.clear()
        }
    }
    func clear() {
        removal?.cancel()
        panel?.orderOut(nil)
        panel = nil
        let complete = onEnd
        onEnd = nil
        complete?()
    }
}

struct SessionSymbol: View {
    let locked: Bool
    let geometry: NotchGeometry
    @ViewState private var visible = false
    @ViewState private var switched = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        let cutout = geometry.cutout
        let size = geometry.size(visible ? .live : .idle, hovering: false)
        let shape = NotchShape(size: size, stretch: 0, openness: 0, hardware: cutout)
        let closed = switched ? locked : !locked
        ZStack {
            Image(systemName: closed ? "lock.fill" : "lock.open.fill")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 14, weight: .semibold))
                .offset(x: -geometry.wingCenter)
            Image(systemName: closed ? "ellipsis" : "checkmark")
                .contentTransition(.opacity)
                .font(.system(size: 12, weight: .bold))
                .offset(x: geometry.wingCenter)
        }
        .foregroundStyle(closed ? Color.white : Color.mint)
        .opacity(visible ? 1 : 0)
        .frame(width: NotchGeometry.canvas.width, height: cutout.height)
        .background(.black)
        .clipShape(shape)
        .frame(height: NotchGeometry.canvas.height, alignment: .top)
        .task {
            withAnimation(reduce ? nil : Motion.expand) { visible = true }
            do {
                try await Task.sleep(for:.milliseconds(190))
                withAnimation(reduce ? nil : Motion.hover) { switched = true }
                try await Task.sleep(for:.milliseconds(680))
                withAnimation(reduce ? nil : Motion.collapse) { visible = false }
            } catch { return }
        }
    }
}
