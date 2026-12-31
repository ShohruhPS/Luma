import AppKit
import CoreAudio
import IOBluetooth
import ObjectiveC.runtime

struct Headset: Equatable {
    enum Style { case classic, pro, modern, max, buds }
    var name: String
    var style: Style
    var address = ""
    var connected = true
    var levels: [(String, Int)] = []
    // IOBluetooth returns zero for unsupported fields, even on a connected
    // headset. An explicit 0% from the system report is handled separately.
    static func bluetoothLevels(_ read: (String) -> Int?) -> [(String, Int)] {
        func percent(_ suffix: String) -> Int? {
            guard let value = read("batteryPercent" + suffix), (1...100).contains(value) else { return nil }
            return value
        }
        var result: [(String, Int)] = []
        if let left = percent("Left") { result.append(("L", left)) }
        if let right = percent("Right") { result.append(("R", right)) }
        if result.isEmpty, let single = percent("Single") ?? percent("Combined") {
            result.append(("Battery", single))
        }
        if let charge = percent("Case") { result.append(("Case", charge)) }
        return result
    }
    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.address == b.address && a.style == b.style && a.connected == b.connected &&
        a.levels.elementsEqual(b.levels, by: ==)
    }
    static func classify(_ vendor: Int?, _ product: Int?) -> Style {
        guard vendor == 0x004c || vendor == 0x05ac else { return .buds }
        switch product {
        case 0x2002, 0x200F: return .classic
        case 0x200E, 0x2014, 0x2024, 0x202F: return .pro
        case 0x2013, 0x2019, 0x201B: return .modern
        case 0x200A, 0x201F: return .max
        default: return .buds
        }
    }
    static func parse(_ name: String, _ info: [String: Any]) -> Headset? {
        let kind = (info["device_minorType"] as? String ?? "").lowercased()
        if ["speaker", "loudspeaker", "car audio", "microphone", "display", "portable audio"].contains(kind) { return nil }
        func code(_ key: String) -> Int? {
            guard let raw = info[key] else { return nil }
            let s = String(describing: raw).lowercased()
            return s.hasPrefix("0x") ? Int(s.dropFirst(2), radix: 16) : Int(s)
        }
        var headset = Headset(name: name, style: classify(code("device_vendorID"),code("device_productID")))
        if let raw = info["device_address"] as? String {
            let hex = raw.lowercased().filter(\.isHexDigit)
            if hex.count == 12 { headset.address = hex }
        }
        func level(_ key: String) -> Int? {
            guard let value = info[key] else { return nil }
            let text = String(describing: value).trimmingCharacters(in: CharacterSet(charactersIn: " %"))
            guard let n = Int(text), (0...100).contains(n) else { return nil }
            return n
        }
        for (key, label) in [("Left","L"),("Right","R")] {
            if let n = level("device_batteryLevel" + key) { headset.levels.append((label,n)) }
        }
        if headset.levels.isEmpty, let n = level("device_batteryLevelMain") ?? level("device_batteryLevel") ?? level("device_batteryLevelCombined") ?? level("device_batteryLevelSingle") {
            headset.levels = [("Battery",n)]
        }
        if let charge = level("device_batteryLevelCase") { headset.levels.append(("Case", charge)) }
        return headset
    }
}

@MainActor
final class HeadphoneMonitor {
    private let events = AudioEvents()
    private var devices: [String:String] = [:]
    private var known: [String:Headset] = [:]
    private var ignored = Set<String>()
    private var tasks: [String:Task<Void,Never>] = [:]
    var changed: ((Headset) -> Void)?
    var updated: ((Headset) -> Void)?

    func start() {
        events.observe(AudioEvents.system, kAudioHardwarePropertyDevices) { [weak self] in self?.rescan() }
        events.observe(AudioEvents.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.rescan() }
        rescan(initial: true)
    }
    func stop() {
        events.clear()
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        devices.removeAll()
        known.removeAll()
        ignored.removeAll()
        changed = nil
        updated = nil
    }
    private func rescan(initial: Bool = false) {
        guard let ids = AudioEvents.objects(kAudioHardwarePropertyDevices) else { return }
        var next = [String:String]()
        for id in ids {
            let type = AudioEvents.number(id, kAudioDevicePropertyTransportType)
            guard type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE,
                  let uid = AudioEvents.string(id, kAudioDevicePropertyDeviceUID),
                  let name = AudioEvents.string(id, kAudioObjectPropertyName) else { continue }
            var stream = AudioEvents.address(kAudioDevicePropertyStreams)
            stream.mScope = kAudioObjectPropertyScopeOutput
            var bytes: UInt32 = 0
            if AudioObjectGetPropertyDataSize(id, &stream, 0, nil, &bytes) == noErr && bytes > 0 {
                next[uid] = name
            }
        }
        let old = devices
        devices = next
        for (uid, name) in old where next[uid] == nil {
            tasks.removeValue(forKey: uid)?.cancel()
            guard ignored.remove(uid) == nil else { continue }
            var item = known.removeValue(forKey: uid) ?? Headset(name:name, style:.buds)
            item.connected = false
            item.levels = []
            changed?(item)
        }
        let additions = next.filter { old[$0.key] == nil }
        guard !additions.isEmpty else { return }
        // Share one snapshot across simultaneous route changes, including wake.
        var snapshot: Task<[Record]?, Never>?
        var retry: Task<[Record]?, Never>?
        for (uid, name) in additions {
            tasks[uid] = Task { [weak self] in
                if !initial {
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                if snapshot == nil { snapshot = Task.detached(priority: .utility) { Self.report(routes: additions) } }
                let records = await snapshot?.value
                guard let self, !Task.isCancelled, self.devices[uid] != nil else { return }
                defer { if !Task.isCancelled { self.tasks[uid] = nil } }
                guard let first = Self.lookup(uid, name, records) else { self.ignored.insert(uid); return }
                self.known[uid] = first
                guard !initial else { return }
                self.changed?(first)
                if first.levels.isEmpty {
                    // Headset services can publish battery data after audio is routed.
                    do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
                    if retry == nil { retry = Task.detached(priority: .utility) { Self.report(routes: additions) } }
                    let item = Self.lookup(uid, name, await retry?.value)
                    guard !Task.isCancelled, self.devices[uid] != nil, let updated = item,
                          !updated.levels.isEmpty || (first.style == .buds && updated.style != .buds) else { return }
                    self.known[uid] = updated
                    self.updated?(updated)
                }
            }
        }
    }
    nonisolated private static func lookup(_ uid: String, _ name: String, _ records: [Record]?) -> Headset? {
        let fallback = Headset(name:name, style:.buds)
        let normalized = uid.lowercased().filter(\.isHexDigit)
        let connected = records?.filter { $0.connected } ?? []
        if let match = connected.first(where: { !$0.address.isEmpty && normalized.contains($0.address) }) {
            return match.headset
        }
        let matches = connected.filter { $0.name == name }
        return matches.count == 1 ? matches[0].headset : fallback
    }

    struct Record {
        let name: String
        let address: String
        let connected: Bool
        let headset: Headset?
        let earphones: Bool
    }

    // Read the paired-device cache only on an audio route change or an
    // Earbuds action. No discovery scan, BLE connection or repeating timer.
    nonisolated static func bluetoothRecords() -> [Record] {
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return paired.compactMap { device in
            guard device.deviceClassMajor == 4, [1, 2, 6].contains(device.deviceClassMinor),
                  let name = device.name, let raw = device.addressString else { return nil }
            let address = raw.lowercased().filter(\.isHexDigit)
            guard address.count == 12 else { return nil }
            // These optional getters vary across macOS versions. Verify arity
            // and scalar/object return type before invoking KVC.
            func number(_ key: String) -> Int? {
                let selector = NSSelectorFromString(key)
                guard device.responds(to: selector),
                      let method = class_getInstanceMethod(type(of: device), selector),
                      method_getNumberOfArguments(method) == 2 else { return nil }
                // Only zero-argument integer and object getters can supply
                // these values. The first type-encoding byte is the return type.
                guard let type = method_getTypeEncoding(method),
                      "cCsSiIlLqQB@".utf8.contains(UInt8(bitPattern: type.pointee)) else { return nil }
                return (device.value(forKey: key) as? NSNumber)?.intValue
            }
            var style = Headset.classify(number("vendorID"), number("productID"))
            if style == .buds { style = Headset.classify(number("PnPVendorID"), number("PnPProductID")) }
            let connected = device.isConnected()
            var item = Headset(name: name, style: style, address: address, connected: connected)
            if connected { item.levels = Headset.bluetoothLevels(number) }
            return Record(name: name, address: address, connected: connected, headset: item, earphones: true)
        }
    }

    nonisolated static func merged(_ report: [Record], with cache: [Record]) -> [Record] {
        var result = report
        for native in cache {
            guard !native.address.isEmpty else { continue }
            guard let index = result.firstIndex(where: { $0.address == native.address }) else {
                result.append(native)
                continue
            }
            let record = result[index]
            guard record.connected, native.connected, var item = record.headset,
                  let other = native.headset else { continue }
            if item.levels.isEmpty { item.levels = other.levels }
            if item.style == .buds { item.style = other.style }
            result[index] = Record(name: record.name, address: record.address, connected: true,
                                   headset: item, earphones: true)
        }
        return result
    }

    // Some headsets only publish a single charge through IOBluetooth. A
    // long-lived device object can have an empty cache even after pairing.
    // Only retry incomplete readings, in a short-lived copy with no UI.
    nonisolated static let batteryArgument = "--earbud-battery-snapshot"
    typealias BatterySnapshot = [String: [String: Int]]

    nonisolated static func writeBatterySnapshot() {
        var snapshot: BatterySnapshot = [:]
        for device in bluetoothRecords() where device.connected {
            guard let levels = device.headset?.levels, !levels.isEmpty else { continue }
            snapshot[device.address] = Dictionary(uniqueKeysWithValues: levels)
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            try? FileHandle.standardOutput.write(contentsOf: data)
        }
    }

    nonisolated static func freshBatteries(timeout: TimeInterval = 2.5) -> BatterySnapshot {
        guard let executable = Bundle.main.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return [:] }
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = [batteryArgument]
        process.qualityOfService = .utility
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let killer = DispatchWorkItem { [process] in
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        guard process.terminationStatus == 0 else { return [:] }
        return (try? JSONDecoder().decode(BatterySnapshot.self, from: data)) ?? [:]
    }

    nonisolated static func fillingMissingLevels(_ records: [Record],
                                                read: () -> BatterySnapshot = { freshBatteries() }) -> [Record] {
        var result = records
        var snapshot: BatterySnapshot?
        for (index, record) in records.enumerated() {
            guard record.connected, record.earphones, !record.address.isEmpty,
                  var item = record.headset, item.levels.isEmpty else { continue }
            if snapshot == nil { snapshot = read() }
            guard let levels = snapshot?[record.address] else { continue }
            for label in ["L", "R", "Battery", "Case"] {
                if let value = levels[label], (1...100).contains(value) {
                    item.levels.append((label, value))
                }
            }
            result[index] = Record(name: record.name, address: record.address, connected: true,
                                   headset: item, earphones: true)
        }
        return result
    }

    nonisolated static func report(routes: [String:String] = [:]) -> [Record]? {
        let native = bluetoothRecords()
        if !routes.isEmpty && routes.allSatisfy({ uid, name in
            guard let device = lookup(uid, name, native) else { return false }
            return !device.levels.isEmpty
        }) { return native }
        let report = systemReport()
        guard report != nil || !native.isEmpty else { return nil }
        return fillingMissingLevels(merged(report ?? [], with: native))
    }

    nonisolated private static func systemReport() -> [Record]? {
        let process = Process(), pipe = Pipe()
        process.qualityOfService = .utility
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType","-json","-timeout","4"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let root = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let groups = root["SPBluetoothDataType"] as? [[String:Any]] else { return nil }
        return records(groups)
    }

    nonisolated static func records(_ groups: [[String:Any]]) -> [Record] {
        var result: [Record] = []
        for group in groups {
            for key in ["device_connected","device_not_connected"] {
                for entry in group[key] as? [[String:[String:Any]]] ?? [] {
                    for (title, info) in entry {
                        let connected = key == "device_connected"
                        let type = (info["device_minorType"] as? String ?? "").lowercased()
                        var headset = Headset.parse(title,info)
                        headset?.connected = connected
                        if !connected { headset?.levels = [] }
                        let audio = ["headset","headphones","earbuds","earphones","hands-free","handsfree"].contains(type)
                            || (headset?.style ?? .buds) != .buds
                        let address = (info["device_address"] as? String ?? "").lowercased().filter(\.isHexDigit)
                        result.append(Record(name:title,address:address.count == 12 ? address : "",
                                             connected:connected,headset:headset,earphones:audio))
                    }
                }
            }
        }
        return result
    }
}
