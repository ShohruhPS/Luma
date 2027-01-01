import AppKit
import EventKit
import Intents

enum Notice: Equatable {
    case device(Headset)
    case focus(Bool?)
    case meeting(String, Date)
    case finished
}

@MainActor
final class Countdown: ObservableObject {
    @Published private(set) var deadline: Date?
    @Published private(set) var paused: TimeInterval?
    @Published private(set) var length: TimeInterval = 0
    static let defaultMinutes = 25
    @Published var minutes = Countdown.defaultMinutes
    var changed: ((Bool) -> Void)?
    private var task: Task<Void,Never>?
    var active: Bool { deadline != nil || paused != nil }

    func remaining(_ now: Date) -> TimeInterval {
        max(0, paused ?? deadline?.timeIntervalSince(now) ?? 0)
    }
    func stamp(_ now: Date) -> String {
        let s = Int(ceil(remaining(now)))
        return s >= 3600 ? String(format:"%d:%02d:%02d",s/3600,s/60%60,s%60) :
                          String(format:"%02d:%02d",s/60,s%60)
    }
    func start() {
        guard minutes > 0 && minutes <= 10080 else { return }
        begin(seconds: TimeInterval(minutes)*60)
    }
    func begin(seconds: TimeInterval) {
        task?.cancel()
        length = seconds
        deadline = Date().addingTimeInterval(seconds)
        paused = nil
        schedule()
        changed?(false)
    }
    func pauseOrResume() {
        if let paused {
            deadline = Date().addingTimeInterval(paused)
            self.paused = nil
        } else if deadline != nil {
            paused = remaining(Date())
            deadline = nil
        } else { return }
        schedule()
        changed?(false)
    }
    func cancel() {
        task?.cancel()
        deadline = nil
        paused = nil
        changed?(false)
    }
    func schedule() {
        task?.cancel()
        guard let deadline else { return }
        task = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0,deadline.timeIntervalSinceNow)), clock: .continuous) }
            catch { return }
            guard let self, !Task.isCancelled, self.deadline == deadline else { return }
            self.deadline = nil
            self.changed?(true)
        }
    }
}

@MainActor
final class FocusChanges {
    private var observers: [NSObjectProtocol] = []
    private var stream: FocusStream?
    private var pending: Task<Void,Never>?
    private var last: Bool?
    private var lastTime = -Double.infinity
    private var generation = 0
    private var receive: ((Notice) -> Void)?

    func start(_ receive: @escaping (Notice) -> Void) {
        stop()
        self.receive = receive
        let token = generation
        stream = FocusStream { [weak self] enabled in
            guard let self, self.generation == token else { return }
            self.received(enabled)
        }
        for name in ["_NSDoNotDisturbEnabledNotification","_NSDoNotDisturbDisabledNotification",
                     "com.apple.donotdisturb.state.changed",
                     "com.apple.notificationcenterui.dnd","com.apple.donotdisturb.mode.changed"] {
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object:nil, queue:.main) { [weak self] note in
                    let info = note.userInfo
                    let value = (info?["enabled"] ?? info?["isEnabled"] ?? info?["isActive"] ?? info?["state"]) as? Bool
                    let flag: Bool? = name == "_NSDoNotDisturbEnabledNotification" ? true :
                                      name == "_NSDoNotDisturbDisabledNotification" ? false : nil
                    MainActor.assumeIsolated {
                        guard let self, self.generation == token else { return }
                        self.received(value ?? flag)
                    }
                })
        }
    }
    private func status() -> Bool? {
        let center = INFocusStatusCenter.default
        guard center.authorizationStatus == .authorized else { return nil }
        return center.focusStatus.isFocused
    }
    func received(_ value: Bool?) {
        guard receive != nil else { return }
        pending?.cancel()
        if let value {
            publish(value)
            return
        }
        // Give a state-bearing signal precedence over a generic change hint.
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.publish(self.status())
        }
    }

    private func publish(_ value: Bool?) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastTime < 1.2, value == nil || value == last { return }
        lastTime = now
        last = value
        receive?(.focus(value))
    }

    func stop() {
        generation &+= 1
        stream = nil
        pending?.cancel()
        pending = nil
        last = nil
        lastTime = -Double.infinity
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        observers.removeAll()
        receive = nil
    }
}

@MainActor
final class MeetingMonitor {
    private var store: EKEventStore?
    private var token: NSObjectProtocol?
    private var pending: Task<Void,Never>?
    private var announced: [String: Date] = [:]
    private var nextAlert = Date.distantPast
    private var receive: ((Notice) -> Void)?
    static var authorized: Bool { EKEventStore.authorizationStatus(for:.event) == .fullAccess }
    static func request() async -> Bool {
        if authorized { return true }
        guard EKEventStore.authorizationStatus(for:.event) == .notDetermined else { return false }
        return (try? await EKEventStore().requestFullAccessToEvents()) == true
    }
    func start(_ receive: @escaping (Notice) -> Void) {
        stop()
        guard Self.authorized else { return }
        self.receive = receive
        store = EKEventStore()
        token = NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:store,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule(after:0.6) }
        }
        reschedule(after:0.1)
    }
    func stop() {
        pending?.cancel()
        if let token { NotificationCenter.default.removeObserver(token) }
        store = nil
        token = nil
        receive = nil
    }
    private func reschedule(after delay: TimeInterval) {
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(max(0.05,delay))) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.read()
        }
    }
    private func read() {
        guard let store, Self.authorized else { stop(); return }
        let now = Date()
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(86400)
        // Include the first five minutes of tomorrow so a midnight meeting
        // is announced before the daily refresh, even across a DST change.
        let predicate = store.predicateForEvents(withStart: now, end: tomorrow.addingTimeInterval(300), calendars: nil)
        announced = announced.filter { $0.value > now }
        var refresh = tomorrow
        for meeting in store.events(matching: predicate).sorted(by: { $0.startDate < $1.startDate }) {
            guard !meeting.isAllDay, meeting.startDate > now, meeting.status != .canceled,
                  meeting.availability != .free,
                  meeting.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true
            else { continue }
            let key = meeting.calendarItemIdentifier + String(meeting.startDate.timeIntervalSince1970)
            guard announced[key] == nil else { continue }
            let due = max(meeting.startDate.addingTimeInterval(-300), nextAlert)
            if due > now {
                refresh = min(refresh, due)
                break
            }
            announced[key] = meeting.startDate
            nextAlert = now.addingTimeInterval(3.2)
            receive?(.meeting(meeting.title ?? "Calendar event", meeting.startDate))
        }
        reschedule(after: refresh.timeIntervalSince(now))
    }
}
