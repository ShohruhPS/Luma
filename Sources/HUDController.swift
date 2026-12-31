import AppKit
import AudioToolbox

enum HUDKind { case volume, brightness }
struct HUDValue {
    let kind: HUDKind
    let level: Double
    var edge: CGFloat {
        if level >= 0.999 { return 1 }
        if level <= 0.001 { return -1 }
        return 0
    }
}

// Treat the private callback only as invalidation. Read using the registered display ID.
private final class BrightnessSource {
    typealias Callback = @convention(c) (UnsafeRawPointer?, UInt32, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
    typealias Register = @convention(c) (UInt32, UInt32, Callback) -> Int32
    typealias Unregister = @convention(c) (UInt32, UInt32) -> Int32
    typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private let read: Read
    private let unregister: Unregister
    let id: UInt32
    static let changed = Notification.Name("LumaBrightnessChanged")

    init?(_ display: UInt32) {
        guard let lib = Self.library,
              let a = dlsym(lib, "DisplayServicesRegisterForBrightnessChangeNotifications"),
              let b = dlsym(lib, "DisplayServicesUnregisterForBrightnessChangeNotifications"),
              let c = dlsym(lib, "DisplayServicesGetBrightness") else { return nil }
        id = display
        unregister = unsafeBitCast(b, to: Unregister.self)
        read = unsafeBitCast(c, to: Read.self)
        guard unsafeBitCast(a, to: Register.self)(display, display, { _,_,_,_ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: BrightnessSource.changed, object: nil) }
        }) == 0 else { return nil }
    }

    func value() -> Double? {
        var level: Float = 0
        return read(id, &level) == 0 ? Double(level) : nil
    }

    func stop() { _ = unregister(id, id) }
}

@MainActor
final class HUDController {
    var onChange: ((HUDValue) -> Void)?
    private var brightness: BrightnessSource?
    private var brightnessToken: NSObjectProtocol?
    private var monitors: [Any] = []
    private var volume: Double?
    private var light: Double?
    private var muted = false
    private var device = AudioDeviceID(0)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var removals: [() -> Void] = []
    private var deviceRemovals: [() -> Void] = []
    private var levels: [AudioObjectPropertyAddress] = []
    private let mute = address(kAudioDevicePropertyMute)
    private let output = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
    private(set) var running = false
    var available: (volume: Bool, brightness: Bool) { (volume != nil, light != nil) }

    func start(display: UInt32) {
        guard !running else { return }
        running = true
        if let remove = listen(system, output, { [weak self] in self?.bindDevice() }) {
            removals.append(remove)
        }
        bindDevice()
        brightness = BrightnessSource(display)
        light = brightness?.value()
        brightnessToken = NotificationCenter.default.addObserver(
            forName: BrightnessSource.changed, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sampleBrightness() }
            }
        // A level at its limit may no longer generate a property change.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined, handler: { [weak self] in self?.key($0) }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .systemDefined, handler: { [weak self] in
            self?.key($0)
            return $0
        }) { monitors.append(local) }
    }

    func stop() {
        running = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let brightnessToken { NotificationCenter.default.removeObserver(brightnessToken) }
        brightnessToken = nil
        brightness?.stop()
        brightness = nil
        (removals + deviceRemovals).forEach { $0() }
        removals.removeAll()
        deviceRemovals.removeAll()
        light = nil
        volume = nil
    }

    private func listen(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress,
                        _ action: @escaping @MainActor () -> Void) -> (() -> Void)? {
        var addr = property
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { if self?.running == true { action() } }
        }
        guard AudioObjectAddPropertyListenerBlock(id, &addr, .main, block) == noErr else { return nil }
        return { AudioObjectRemovePropertyListenerBlock(id, &addr, .main, block) }
    }

    private func bindDevice() {
        deviceRemovals.forEach { $0() }
        deviceRemovals.removeAll()
        volume = nil
        guard let id: UInt32 = read(system, output), id != 0 else { return }
        device = id
        levels = [address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
                  address(kAudioDevicePropertyVolumeScalar)]
        if levels.allSatisfy({ (read(id, $0) as Float?) == nil }) {
            levels = [1, 2].map { address(kAudioDevicePropertyVolumeScalar, element: $0) }
        }
        for property in levels + [mute] {
            if let remove = listen(id, property, { [weak self] in self?.sampleVolume() }) {
                deviceRemovals.append(remove)
            }
        }
        sampleVolume()
    }

    private func sampleVolume() {
        let samples: [Float] = levels.compactMap { read(device, $0) }
        guard let first = samples.first else { return }
        let level = levels.first?.mElement == 0 ? Double(first) : Double(samples.reduce(0,+)) / Double(samples.count)
        let isMuted = (read(device, mute) as UInt32? ?? 0) != 0
        defer { volume = level; muted = isMuted }
        guard let volume, abs(volume-level) > 0.0001 || muted != isMuted else { return }
        onChange?(.init(kind: .volume, level: isMuted ? 0 : level))
    }

    private func sampleBrightness() {
        guard let value = brightness?.value(), value.isFinite else { return }
        defer { light = value }
        guard let light, abs(light-value) > 0.0001 else { return }
        onChange?(.init(kind: .brightness, level: value))
    }

    private func key(_ event: NSEvent) {
        guard event.subtype.rawValue == 8, (event.data1 >> 8) & 255 == 10 else { return }
        if let value = Self.limit(key: (event.data1 >> 16) & 65535, volume: muted ? 0 : volume, light: light) {
            onChange?(value)
        }
    }

    static func limit(key: Int, volume: Double?, light: Double?) -> HUDValue? {
        guard (0...3).contains(key), let value = key < 2 ? volume : light else { return nil }
        let up = key % 2 == 0
        guard up ? value >= 0.999 : value <= 0.001 else { return nil }
        return HUDValue(kind: key < 2 ? .volume : .brightness, level: up ? 1 : 0)
    }
}

private func address(_ selector: AudioObjectPropertySelector, scope: UInt32 = kAudioObjectPropertyScopeOutput,
                     element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: scope, mElement: element)
}

private func read<T: Numeric>(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) -> T? {
    var addr = property
    var bytes = UInt32(MemoryLayout<T>.size)
    var result: T = 0
    let status = withUnsafeMutableBytes(of: &result) {
        AudioObjectGetPropertyData(device, &addr, 0, nil, &bytes, $0.baseAddress!)
    }
    return status == noErr ? result : nil
}
