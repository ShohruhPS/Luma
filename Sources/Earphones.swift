import AppKit
import IOBluetooth

@MainActor
final class EarphoneStore: ObservableObject {
    @Published private(set) var devices: [Headset] = []
    @Published private(set) var selected = ""
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    private var checked = -Double.infinity
    private var retriedMissing = false
    private var changesDuringRefresh: [String: Headset] = [:]
    private var preferred: Headset?
    var current: Headset? { devices.first { $0.address == selected } ?? devices.first }
    private var visible = false

    // The normal connection monitor supplies changes. Only opening this tab or
    // performing an explicit action requires a list of disconnected devices.
    func opened() {
        visible = true
        if let preferred {
            select(preferred)
            self.preferred = nil
        }
        let missing = current.map { $0.connected && $0.levels.isEmpty } ?? false
        let cooldown: TimeInterval = (missing && !retriedMissing) ? 1 : 6
        if ProcessInfo.processInfo.systemUptime - checked > cooldown { refresh() }
    }
    func closed() { visible = false }
    func prefer(_ item: Headset) { preferred = item }
    func changed(_ item: Headset) {
        checked = -.infinity
        retriedMissing = false
        if busy {
            if !item.address.isEmpty { changesDuringRefresh[item.address] = item }
            return
        }
        if !item.address.isEmpty, let index = devices.firstIndex(where: { $0.address == item.address }) {
            if devices[index] != item { devices[index] = item }
            if selected == item.address { error = nil }
        } else if visible { refresh() }
    }
    private func select(_ item: Headset) {
        if !item.address.isEmpty { selected = item.address }
        else if let match = devices.first(where: { $0.name == item.name }) { selected = match.address }
        error = nil
    }
    func cycle(_ offset: Int) {
        guard !busy, !devices.isEmpty else { return }
        let index = devices.firstIndex { $0.address == selected } ?? 0
        select(devices[(index + offset + devices.count) % devices.count])
    }
    nonisolated static func list(_ records: [HeadphoneMonitor.Record]) -> [Headset] {
        var seen = Set<String>()
        return records.compactMap { record -> Headset? in
            guard record.earphones, !record.address.isEmpty, seen.insert(record.address).inserted else { return nil }
            return record.headset
        }.sorted {
            if $0.connected != $1.connected { return $0.connected }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    func refresh() { run(nil) }
    func toggle(_ item: Headset) {
        guard current == item else { return }
        run(item)
    }
    private func run(_ item: Headset?) {
        guard !busy else { return }
        busy = true
        error = nil
        Task { [weak self] in
            let result = await Task.detached(priority:.userInitiated) {
                let ok = item.map(Self.request) ?? false
                if ok { try? await Task.sleep(for:.milliseconds(650)) }
                var list = HeadphoneMonitor.report().map(Self.list)
                if ok, let item, let current = list?.first(where: { $0.address == item.address }),
                   current.connected == item.connected, !item.connected {
                    try? await Task.sleep(for: .milliseconds(650))
                    list = HeadphoneMonitor.report().map(Self.list)
                }
                return list
            }.value
            self?.finish(result, after:item)
        }
    }
    private func finish(_ snapshot: [Headset]?, after item: Headset?) {
        let updates = changesDuringRefresh
        changesDuringRefresh.removeAll()
        busy = false
        error = nil
        guard var result = snapshot else {
            devices = []
            error = "Bluetooth unavailable"
            return
        }
        // An alert can receive the charge while the tab is loading its list.
        // A slower snapshot must not discard that update or undo a disconnect.
        for (address, var newer) in updates {
            if let i = result.firstIndex(where: { $0.address == address }) {
                if newer.connected && newer.levels.isEmpty && result[i].connected {
                    newer.levels = result[i].levels
                }
                result[i] = newer
            } else if newer.connected { result.insert(newer, at: 0) }
        }
        let previous = current
        if devices != result { devices = result }
        checked = ProcessInfo.processInfo.systemUptime
        if !result.contains(where: { $0.address == selected }) { selected = result.first?.address ?? "" }
        let missing = current.map { $0.connected && $0.levels.isEmpty } ?? false
        retriedMissing = missing && previous?.connected == true && previous?.levels.isEmpty == true && previous?.address == current?.address
        if let item {
            let updated = result.first(where: { $0.address == item.address })
            if updated == nil || updated?.connected == item.connected {
                error = item.connected ? "Couldn’t disconnect" : "Couldn’t connect"
            }
        }
    }
    nonisolated private static func request(_ item: Headset) -> Bool {
        let hex = Array(item.address)
        guard hex.count == 12, hex.allSatisfy(\.isHexDigit) else { return false }
        let address = stride(from:0,to:12,by:2).map { String(hex[$0...($0+1)]) }.joined(separator:"-")
        guard let device = IOBluetoothDevice(addressString:address), device.isPaired() else { return false }
        let connect = !item.connected
        if device.isConnected() == connect { return true }
        let result = connect ? device.openConnection() : device.closeConnection()
        return result == kIOReturnSuccess || device.isConnected() == connect
    }

    #if DIAGNOSTICS
    func simulateLoading() { busy = true }
    func simulate(_ items: [Headset], after item: Headset? = nil) { finish(items, after:item) }
    var hasRetriedMissing: Bool { retriedMissing }
    #endif
}
