import Foundation

// Modern macOS can toggle Do Not Disturb without posting any of the older
// distributed notifications. Only subscribe to new state updates from the
// current user's Control Center. No history, polling or access to the Focus DB.
final class FocusStream {
    private let process = Process()
    private var listener: Task<Void, Never>?

    static let predicate = #"""
        process == "ControlCenter" AND subsystem == "com.apple.controlcenter"
        AND category == "system-banners" AND formatString BEGINSWITH "show focus mode banner:"
        """#

    init?(_ changed: @escaping @MainActor @Sendable (Bool) -> Void) {
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--process", "ControlCenter", "--user", String(getuid()),
                             "--level", "default", "--type", "log", "--style", "ndjson",
                             "--no-backtrace", "--predicate", Self.predicate]
        process.qualityOfService = .utility
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let reader = pipe.fileHandleForReading
        listener = Task.detached(priority: .utility) {
            do {
                for try await line in reader.bytes.lines {
                    try Task.checkCancellation()
                    guard let enabled = Self.state(line) else { continue }
                    await changed(enabled)
                }
            } catch {
                // Closing the stream is normal on lock, sleep and preference changes.
            }
        }
    }

    deinit {
        listener?.cancel()
        if process.isRunning { process.terminate() }
    }

    private struct Entry: Decodable { let eventMessage: String }

    // Control Center emits the same public isOn flag for the moon key and
    // the menu. Leave the activity name private and ignore unknown formats.
    static func state(_ line: String) -> Bool? {
        guard line.first == "{",
              let message = try? JSONDecoder().decode(Entry.self, from: Data(line.utf8)).eventMessage,
              message.hasPrefix("show focus mode banner:"),
              let marker = message.range(of: ", isOn: ", options: .backwards) else { return nil }
        switch message[marker.upperBound...] {
        case "true", "1": return true
        case "false", "0": return false
        default: return nil
        }
    }
}
