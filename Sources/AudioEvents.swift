import AppKit
import CoreAudio

// Subscribe to device and process properties only. No tap or audio samples.
@MainActor
final class AudioEvents {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    private var removals: [() -> Void] = []
    private var epoch = 0

    func observe(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                 _ action: @escaping @MainActor () -> Void) {
        var address = Self.address(selector)
        let token = epoch
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                if self?.epoch == token { action() }
            }
        }
        if AudioObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr {
            removals.append { AudioObjectRemovePropertyListenerBlock(id, &address, .main, block) }
        }
    }
    func clear() {
        epoch += 1
        removals.forEach { $0() }
        removals.removeAll()
    }
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    static func objects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID]? {
        var key = address(selector)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &key, 0, nil, &bytes) == noErr else { return nil }
        if bytes == 0 { return [] }
        var values = [UInt32](repeating: 0, count: Int(bytes)/4)
        guard AudioObjectGetPropertyData(system, &key, 0, nil, &bytes, &values) == noErr else { return nil }
        return Array(values.prefix(Int(bytes)/4))
    }
    static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var key = address(selector)
        var value: UInt32 = 0, bytes: UInt32 = 4
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &bytes, &value) == noErr else { return 0 }
        return value
    }
    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var key = address(selector)
        var value: Unmanaged<CFString>?
        var bytes = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &bytes, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

// Only watch media apps. A short delay filters most notification sounds.
// Running output means the app has an active stream, not necessarily a song.
@MainActor
final class PlaybackSources {
    private let list = AudioEvents()
    private var streams: [AudioObjectID: AudioEvents] = [:]
    private var sources: [AudioObjectID: String] = [:]
    private var owners: [AudioObjectID: pid_t] = [:]
    private var refresh: Task<Void, Never>?
    private var needsBind = false
    private var pending: Task<Void, Never>?
    private var candidate: String?
    private var active: String?
    var changed: ((String?) -> Void)?
    static let telegram = ["ru.keepcoder.Telegram", "org.telegram.desktop", "com.tdesktop.Telegram"]
    static let apps = telegram + ["org.videolan.vlc", "com.colliderli.iina", "io.mpv", "com.spotify.client",
                       "com.apple.Music", "com.apple.QuickTimePlayerX", "com.apple.podcasts",
                       "com.apple.TV", "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
                       "com.microsoft.edgemac", "company.thebrowser.Browser", "com.brave.Browser"]
    #if DIAGNOSTICS
    var monitoredApps = PlaybackSources.apps
    #else
    private let monitoredApps = PlaybackSources.apps
    #endif
    func start() {
        list.observe(AudioEvents.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in
            self?.scheduleRefresh(rebind: true)
        }
        bind()
        sample()
    }
    // Core Audio often delivers running, input and output changes together.
    // Read their final values once on the next turn, without a polling timer.
    private func scheduleRefresh(rebind: Bool = false) {
        needsBind = needsBind || rebind
        guard refresh == nil else { return }
        refresh = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.refresh = nil
            if self.needsBind {
                self.needsBind = false
                self.bind()
            }
            self.sample()
        }
    }
    private func bind() {
        guard let ids = AudioEvents.objects(kAudioHardwarePropertyProcessObjectList) else { return }
        var next: [AudioObjectID: String] = [:]
        var currentOwners: [AudioObjectID: pid_t] = [:]
        for id in ids {
            // Keep only identities that still exist in the latest process list.
            // A recycled audio object must be classified and observed anew.
            let pid = pid_t(bitPattern: AudioEvents.number(id, kAudioProcessPropertyPID))
            if pid > 0, owners[id] == pid {
                currentOwners[id] = pid
                next[id] = sources[id]
                continue
            }
            streams.removeValue(forKey: id)?.clear()
            let identifier = AudioEvents.string(id, kAudioProcessPropertyBundleID) ?? ""
            if let app = monitoredApps.first(where: { identifier == $0 || identifier.hasPrefix($0 + ".") }) {
                next[id] = app
            } else if pid > 0, let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier {
                if monitoredApps.contains(app) { next[id] = app }
            } else if identifier.isEmpty {
                continue // Retry unresolved processes on the next list change.
            }
            if pid > 0 { currentOwners[id] = pid }
        }
        owners = currentOwners
        for id in sources.keys where next[id] == nil {
            streams.removeValue(forKey: id)?.clear()
        }
        for id in next.keys where streams[id] == nil {
            let stream = AudioEvents()
            streams[id] = stream
            for key in [kAudioProcessPropertyIsRunning,kAudioProcessPropertyIsRunningOutput,kAudioProcessPropertyIsRunningInput] {
                stream.observe(id, key) { [weak self] in self?.scheduleRefresh() }
            }
        }
        sources = next
    }
    private func sample() {
        let playing = sources.compactMap { pair -> String? in
            guard AudioEvents.number(pair.key, kAudioProcessPropertyIsRunningOutput) != 0,
                  AudioEvents.number(pair.key, kAudioProcessPropertyIsRunningInput) == 0 else { return nil }
            return pair.value
        }
        consider(playing)
    }
    func consider(_ playing: [String]) {
        var next = monitoredApps.first(where: playing.contains)
        // An outgoing message can keep Telegram's audio device open beyond
        // the send sound. Don't let it interrupt an existing stream.
        if let active, playing.contains(active), let first = next, Self.telegram.contains(first) {
            next = active
        }
        guard next != candidate else { return }
        candidate = next
        pending?.cancel()
        guard next != active else { return }
        let delay = next.map { Self.telegram.contains($0) ? 4000 : 1250 } ?? 280
        pending = Task { [weak self, next] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.active = next
            self.changed?(next)
        }
    }
    func stop() {
        refresh?.cancel()
        refresh = nil
        needsBind = false
        list.clear()
        streams.values.forEach { $0.clear() }
        streams.removeAll()
        sources.removeAll()
        owners.removeAll()
        pending?.cancel()
        active = nil
        candidate = nil
        changed = nil
    }
}
