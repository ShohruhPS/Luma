import SwiftUI
import ServiceManagement

@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    private static let factory: [String: Any] = [
        "tuckTabs": true, "tuckSpaces": true, "glow": true, "hideFullscreen": true,
        "lockAnimation": true, "focus": true, "headphones": true, "meetings": false,
        "shelf": true, "battery": true, "haptics": true, "media": true,
        "hud": true, "icon": true, "width": 0.0, "height": 0.0, "minimizeDelay": Motion.grace
    ]
    private var loading = false
    static let delayRange = 0.0...2.0
    // Only the next pointer exit needs this value. Changing it must never
    // rebuild panels or restart media, Bluetooth and audio listeners.
    @Published var minimizeDelay = Motion.grace {
        didSet {
            if !loading, oldValue != minimizeDelay { defaults.set(minimizeDelay, forKey: "minimizeDelay") }
        }
    }
    var changed: ((String) -> Void)?
    var showTour: (() -> Void)?
    let timer = Countdown()
    @Published var tuckTabs = false { didSet { save(tuckTabs,"tuckTabs") } }
    @Published var tuckSpaces = false { didSet { save(tuckSpaces,"tuckSpaces") } }
    @Published var glow = false { didSet { save(glow, "glow") } }
    @Published var lockAnimation = false { didSet { save(lockAnimation, "lockAnimation") } }
    @Published var hideFullscreen = false { didSet { save(hideFullscreen, "hideFullscreen") } }
    lazy var earphones = EarphoneStore()
    @Published var headphones = false { didSet { if oldValue != headphones { save(headphones, "headphones") } } }
    @Published var focus = false { didSet { if oldValue != focus { save(focus, "focus") } } }
    @Published var meetings = false { didSet { if oldValue != meetings { save(meetings, "meetings") } } }
    @Published var haptics = false { didSet { save(haptics, "haptics") } }
    @Published var media = false { didSet { save(media, "media") } }
    @Published var hud = false { didSet { save(hud, "hud") } }
    @Published var shelf = false { didSet { save(shelf, "shelf") } }
    @Published var battery = false { didSet { save(battery, "battery") } }
    @Published var icon = false { didSet { save(icon, "icon") } }
    @Published var width = 0.0 { didSet { save(width, "width") } }
    @Published var height = 0.0 { didSet { save(height, "height") } }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: Self.factory)
        load()
    }

    func restoreDefaults() {
        // Keep the tour, updater identity and unrelated system defaults intact.
        for key in Self.factory.keys { defaults.removeObject(forKey: key) }
        load()
        timer.minutes = Countdown.defaultMinutes
        changed?("reset")
    }

    private func load() {
        loading = true
        defer { loading = false }
        let delay = defaults.double(forKey: "minimizeDelay")
        minimizeDelay = Self.delayRange.contains(delay) ? delay : Motion.grace
        tuckTabs = defaults.bool(forKey: "tuckTabs")
        tuckSpaces = defaults.bool(forKey: "tuckSpaces")
        glow = defaults.bool(forKey: "glow")
        hideFullscreen = defaults.bool(forKey: "hideFullscreen")
        lockAnimation = defaults.bool(forKey: "lockAnimation")
        headphones = defaults.bool(forKey:"headphones")
        focus = defaults.bool(forKey:"focus")
        meetings = defaults.bool(forKey:"meetings") && MeetingMonitor.authorized
        haptics = defaults.bool(forKey: "haptics")
        media = defaults.bool(forKey: "media")
        hud = defaults.bool(forKey: "hud")
        shelf = defaults.bool(forKey: "shelf")
        battery = defaults.bool(forKey: "battery")
        icon = defaults.bool(forKey: "icon")
        width = min(2, max(-2, defaults.double(forKey: "width")))
        height = min(2, max(-2, defaults.double(forKey: "height")))
    }
    private func save(_ value: Any, _ name: String) {
        guard !loading else { return }
        defaults.set(value, forKey: name)
        changed?(name)
    }
}

struct SettingsView: View {
    @ObservedObject var options: Preferences
    @ViewState private var login = SMAppService.mainApp.status == .enabled
    @ViewState private var message = ""
    @ViewState private var denied = false
    @ViewState private var requesting = false
    @ViewState private var resetCount = 0
    var body: some View {
        Form {
            Section {
                Button("Replay the welcome tour") { options.showTour?() }
                Toggle("Launch at login", isOn: Binding(get: { login }, set: setLogin))
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
                Toggle("Show menu bar icon", isOn: $options.icon)
                if !options.icon {
                    Text("Open Luma again in Finder to return to Settings.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Haptic feedback", isOn: $options.haptics)
                Toggle("Hide in full screen", isOn: $options.hideFullscreen)
                DisclosureGroup("Motion and appearance") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Minimize delay")
                            Spacer()
                            Text(delayLabel).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $options.minimizeDelay, in: Preferences.delayRange, step: 0.02)
                            .accessibilityLabel("Minimize delay")
                            .accessibilityValue(delayLabel)
                        Text("How long to stay open after the pointer leaves.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Album artwork glow", isOn: $options.glow).disabled(!options.media)
                    Toggle("Lock and unlock animation", isOn: $options.lockAnimation)
                    Toggle("Tuck when switching tabs", isOn: $options.tuckTabs)
                    Toggle("Tuck on desktop swipes and ⌘Tab", isOn: $options.tuckSpaces)
                }
                DisclosureGroup("Player and files") {
                    Toggle("Media Live Activity", isOn: $options.media)
                    Toggle("File Shelf & AirDrop", isOn: $options.shelf)
                }
                DisclosureGroup("Alerts and indicators") {
                    Toggle("Battery charging", isOn: $options.battery)
                    Toggle("Volume and brightness", isOn: $options.hud)
                    Toggle("Bluetooth earphones", isOn:$options.headphones)
                    Toggle("Focus changes", isOn:$options.focus)
                    if options.focus {
                        Text("Shows Focus on or off using live macOS Focus log events. Luma keeps no history.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Calendar & upcoming meetings", isOn:Binding(get: { options.meetings }, set: { value in
                        if !value { options.meetings = false; denied = false; return }
                        requesting = true
                        Task {
                            let ok = await MeetingMonitor.request()
                            options.meetings = ok
                            denied = !ok
                            requesting = false
                        }
                    })).disabled(requesting)
                    if denied {
                        Text("Allow Luma in System Settings → Privacy & Security → Calendars.").font(.caption)
                    } else {
                        Text("Show event titles five minutes before busy events.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                DisclosureGroup("Notch alignment") {
                    nudge("Width", $options.width)
                    nudge("Height", $options.height)
                }
            }
            Section("Timer") {
                TimerSettings(timer:options.timer).id(resetCount)
            }
            #if PUBLIC_UPDATES
            UpdateSettings().id(resetCount)
            #endif
            Section {
                Button("Restore Defaults", action: restoreDefaults)
                    .disabled(requesting)
                    .help("Reset all settings and turn off Launch at Login. Keep files and active timers.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 412, height: 610)
    }

    private func restoreDefaults() {
        options.restoreDefaults()
        denied = false
        message = ""
        let status = SMAppService.mainApp.status
        if status == .enabled || status == .requiresApproval { setLogin(false) }
        else { login = false }
        #if PUBLIC_UPDATES
        Updates.restoreDefaults()
        #endif
        resetCount += 1
    }

    private var delayLabel: String {
        let delay = options.minimizeDelay
        if delay == 0 { return "Immediately" }
        if delay < 1 { return "\(Int((delay * 1000).rounded())) ms" }
        return delay.formatted(.number.precision(.fractionLength(2))) + " s"
    }

    private func nudge(_ name: String, _ value: Binding<Double>) -> some View {
        Stepper(value: value, in: -2...2, step: 0.5) {
            HStack {
                Text(name)
                Spacer()
                Text(String(format: "%+.1f pt", value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            message = SMAppService.mainApp.status == .requiresApproval ? "Allow Luma in System Settings → Login Items." : ""
        } catch { message = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }
}
