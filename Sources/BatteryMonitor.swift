import AppKit
import IOKit.ps

struct BatteryReading: Equatable {
    let pluggedIn: Bool
    let percent: Int

    enum Alert { case connected, unplugged, low, critical }
    func alert(after previous: Self) -> Alert? {
        if pluggedIn != previous.pluggedIn {
            if pluggedIn { return .connected }
            return percent <= 10 ? .critical : (percent <= 15 ? .low : .unplugged)
        }
        guard !pluggedIn else { return nil }
        if percent <= 10 && previous.percent > 10 { return .critical }
        if percent <= 15 && previous.percent > 15 { return .low }
        return nil
    }
}

@MainActor
final class BatteryMonitor {
    private var source: CFRunLoopSource?
    private(set) var last: BatteryReading?
    var running: Bool { source != nil }
    private var receive: ((BatteryReading, BatteryReading.Alert?) -> Void)?

    func start(_ receive: @escaping (BatteryReading, BatteryReading.Alert?) -> Void) {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let ref = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue().read()
            }
        }, context)?.takeRetainedValue() else { return }
        self.receive = receive
        source = ref
        CFRunLoopAddSource(CFRunLoopGetMain(), ref, .commonModes)
        read()
    }

    func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        source = nil
        receive = nil
        last = nil
    }

    private func read() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let devices = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for device in devices {
            guard let info = IOPSGetPowerSourceDescription(snapshot, device)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let state = info[kIOPSPowerSourceStateKey] as? String,
                  state == kIOPSACPowerValue || state == kIOPSBatteryPowerValue,
                  let current = info[kIOPSCurrentCapacityKey] as? Int,
                  let maxCapacity = info[kIOPSMaxCapacityKey] as? Int, maxCapacity > 0 else { continue }
            accept(BatteryReading(pluggedIn: state == kIOPSACPowerValue,
                                  percent: min(100, max(0, (100 * current + maxCapacity / 2) / maxCapacity))))
            return
        }
    }

    func accept(_ value: BatteryReading) {
        guard value != last else { return }
        let previous = last
        last = value
        if let previous { receive?(value, value.alert(after: previous)) }
    }
}
