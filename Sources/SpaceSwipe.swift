import AppKit
import Synchronization

// The Dock owns three/four-finger gestures, so a normal scroll-wheel monitor can
// miss their entire beginning. Reduce contact frames locally to two edge events.
// No contact history is collected. Only the current gesture origin is retained.
struct SpaceSwipeDetector {
    enum Edge { case began, ended }
    private var count = 0
    private var origin = CGPoint.zero
    private var active = false

    mutating func sample(fingers: Int, rawCount: Int? = nil, center: CGPoint, allowThreeFinger: Bool = true) -> Edge? {
        let raw = rawCount ?? fingers
        // An extra resting finger during a recognized swipe is not a lift.
        if active && fingers > 4 { return nil }
        // On 4-finger Space swipes with three-finger drag enabled, one finger
        // can briefly dip out of contact phase while all four remain on the pad.
        // Hold the current gesture origin/active state instead of resetting or ending early.
        if !allowThreeFinger && raw >= 4 && fingers == 3 && (count == 4 || active) {
            return nil
        }
        guard fingers == 4 || (allowThreeFinger && fingers == 3) else {
            let result: Edge? = active ? .ended : nil
            self = Self()
            return result
        }
        guard !active else { return nil }
        if count != fingers {
            count = fingers
            origin = center
            return nil
        }
        let x = abs(center.x - origin.x)
        let y = abs(center.y - origin.y)
        // Less than a millimetre of motion, but enough to reject touchdown jitter.
        guard x >= 0.004, x > y * 1.45 else { return nil }
        active = true
        return .began
    }
}

@MainActor
final class SpaceSwipeSource {
    static let shared = SpaceSwipeSource()
    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (Device?, UnsafeRawPointer?, Int32, Double, Int32) -> Void
    private typealias Register = @convention(c) (Device, Callback) -> Void
    private typealias Start = @convention(c) (Device, Int32) -> Int32
    private typealias Stop = @convention(c) (Device) -> Int32
    private typealias Running = @convention(c) (Device) -> Bool
    private typealias Create = @convention(c) () -> Device?

    private struct Source {
        let device: Device
        let start: Start
        let stop: Stop
        let running: Running

        init?() {
            let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let lib = dlopen(path, RTLD_LAZY | RTLD_LOCAL),
                  let create = dlsym(lib, "MTDeviceCreateDefault"),
                  let register = dlsym(lib, "MTRegisterContactFrameCallback"),
                  let begin = dlsym(lib, "MTDeviceStart"),
                  let end = dlsym(lib, "MTDeviceStop"),
                  let isRunning = dlsym(lib, "MTDeviceIsRunning"),
                  let trackpad = unsafeBitCast(create, to: Create.self)() else { return nil }
            device = trackpad
            start = unsafeBitCast(begin, to: Start.self)
            stop = unsafeBitCast(end, to: Stop.self)
            running = unsafeBitCast(isRunning, to: Running.self)
            // The device and callback live for the process lifetime. Sleep stops
            // delivery without racing callback removal on a framework worker.
            unsafeBitCast(register, to: Register.self)(device, { _, raw, count, _, _ in
                SpaceSwipeSource.receive(raw, count)
            })
        }
    }

    private struct State {
        var generation = 0
        var allowThreeFinger = true
        var detector = SpaceSwipeDetector()
    }
    private nonisolated static let state = Mutex(State())
    private lazy var source = Source()
    private var generation = 0
    private var deliver: ((SpaceSwipeDetector.Edge) -> Void)?
    private(set) var connected = false

    private static func threeFingerDragEnabled() -> Bool {
        for domain in ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"] {
            if let value = CFPreferencesCopyAppValue("TrackpadThreeFingerDrag" as CFString, domain as CFString) as? Bool, value {
                return true
            }
        }
        return false
    }

    func start(_ handler: @escaping (SpaceSwipeDetector.Edge) -> Void) {
        guard let source else { return }
        deliver = handler
        let allowThree = !Self.threeFingerDragEnabled()
        generation = Self.state.withLock { state in
            state.generation += 1
            state.allowThreeFinger = allowThree
            state.detector = SpaceSwipeDetector()
            return state.generation
        }
        if !source.running(source.device) { _ = source.start(source.device, 0) }
        connected = source.running(source.device)
    }

    func stop() {
        guard deliver != nil else { return }
        deliver = nil
        if connected, let source { _ = source.stop(source.device) }
        connected = false
        Self.state.withLock { $0.detector = SpaceSwipeDetector() }
    }

    private nonisolated static func receive(_ raw: UnsafeRawPointer?, _ count: Int32) {
        var fingers = 0
        var sum = CGPoint.zero
        // arm64 MTTouch records have a 96-byte stride. Read only contact state
        // and normalized X/Y for candidate multi-finger frames.
        if let raw, (3...10).contains(count) {
            for i in 0..<Int(count) {
                let record = raw.advanced(by: i * 96)
                let phase = record.loadUnaligned(fromByteOffset: 20, as: Int32.self)
                guard phase == 3 || phase == 4 else { continue }
                let x = record.loadUnaligned(fromByteOffset: 32, as: Float.self)
                let y = record.loadUnaligned(fromByteOffset: 36, as: Float.self)
                guard (0...1).contains(x), (0...1).contains(y) else { continue }
                fingers += 1
                sum.x += CGFloat(x)
                sum.y += CGFloat(y)
            }
        }
        let n = CGFloat(max(1, fingers))
        let center = CGPoint(x: sum.x/n, y: sum.y/n)
        let change = state.withLock { state -> (SpaceSwipeDetector.Edge, Int)? in
            guard let edge = state.detector.sample(fingers: fingers, rawCount: Int(count), center: center,
                                                   allowThreeFinger: state.allowThreeFinger) else { return nil }
            return (edge, state.generation)
        }
        guard let (edge, generation) = change else { return }
        DispatchQueue.main.async {
            if shared.generation == generation { shared.deliver?(edge) }
        }
    }
}
