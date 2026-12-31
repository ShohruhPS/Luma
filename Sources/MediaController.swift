// SPDX-License-Identifier: GPL-3.0-only
// Adapter invocation based on boring.notch's NowPlayingController. See NOTICE.md.
import AppKit
import CryptoKit
import ImageIO

struct Track {
    // Ignore invalid durations before conversion to integral seconds/microseconds.
    static func duration(seconds: Double) -> Double {
        seconds.isFinite && seconds > 0 && seconds < Double(Int64.max) / 1e6 ? seconds : 0
    }
    var title = ""
    var artist = ""
    var playing = false
    var duration = 0.0
    var elapsed = 0.0
    var timestamp = Date()
    var rate = 1.0
    var cover: CGImage?
    var tint: NSColor = .white
    var sourceID: String?
    var sourceOnly = false

    @MainActor static func resolved(_ track: Track, output: String?) -> Track {
        if track.playing && !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return track }
        if track.playing, let source = track.sourceID, PlaybackSources.telegram.contains(source),
           track.duration <= 0, output != source {
            // Untitled Telegram events need the same sustained output as
            // the Core Audio fallback. Named tracks bypass this gate.
            return resolved(Track(), output: output)
        }
        // A player may keep its output stream alive after reporting pause.
        // Never promote that same session to an app-only playing card.
        if !track.playing, let output {
            let samePlayer = track.sourceID == output || track.sourceID?.hasPrefix(output + ".") == true ||
                (output == "com.apple.Safari" && track.sourceID?.hasPrefix("com.apple.WebKit.") == true)
            if samePlayer && (!track.title.isEmpty || output == "com.spotify.client") { return track }
            if track.sourceID == nil && output == "com.spotify.client" && !track.title.isEmpty { return track }
        }
        let id = track.playing ? (track.sourceID ?? output) : output
        guard let id else {
            if track.playing {
                var live = track
                live.title = "Playing audio"
                return live
            }
            return track
        }
        let app = NSRunningApplication.runningApplications(withBundleIdentifier:id).first
        let name = app?.localizedName ?? (id.lowercased().contains("telegram") ? "Telegram" : "Audio")
        var live = track.playing ? track : Track()
        live.playing = true
        live.title = name
        live.artist = "Audio active"
        live.sourceID = id
        live.sourceOnly = !track.playing
        if live.cover == nil, let icon = app?.icon {
            var rect = CGRect(x:0,y:0,width:96,height:96)
            live.cover = icon.cgImage(forProposedRect:&rect,context:nil,hints:nil)
        }
        return live
    }
    @MainActor func openSource() {
        guard let sourceID, let app = NSRunningApplication.runningApplications(withBundleIdentifier:sourceID).first else { return }
        app.activate(options: [])
    }

    func position(at now: Date) -> Double {
        PlaybackClock(self).position(at: now)
    }
}

// A small snapshot for the open scrubber, without artwork or metadata.
struct PlaybackClock: Equatable {
    let duration: Double
    let rate: Double
    let elapsed: Double
    let timestamp: Date

    init(_ track: Track) {
        duration = track.duration
        rate = track.playing ? track.rate : 0
        elapsed = track.elapsed
        timestamp = track.timestamp
    }

    func position(at now: Date) -> Double {
        max(0, min(duration, elapsed + now.timeIntervalSince(timestamp) * rate))
    }

    func needsUpdate(_ track: Track) -> Bool {
        guard duration == track.duration, rate == (track.playing ? track.rate : 0) else { return true }
        if rate == 0 { return elapsed != track.elapsed }
        // Ignore timestamp jitter below 40 ms. Real seeks retarget immediately.
        return abs(elapsed + track.timestamp.timeIntervalSince(timestamp) * rate - track.elapsed) > 0.04
    }
}

// One decoder per adapter stream. All JSON and thumbnail work stays off the UI thread.
final class StreamDecoder {
    private var buffer = Data()
    private let maximumLineBytes: Int
    private var discarding = false
    init(maximumLineBytes: Int = 16 * 1024 * 1024) {
        self.maximumLineBytes = maximumLineBytes
    }
    private var current = Track()
    // Some players resend the full cover with each status packet. Keep only
    // a digest beside the current thumbnail, never a copy of the original.
    private var artworkID: SHA256.Digest?

    func feed(_ data: Data, emit: (Track) -> Void) {
        // Artwork can arrive in hundreds of pipe reads. Search each byte once
        // and retain only the unfinished record between callbacks.
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: 10) {
            if discarding || end - start > maximumLineBytes - buffer.count {
                buffer = Data()
                discarding = false
                start = data.index(after: end)
                continue
            }
            let line: Data
            if buffer.isEmpty {
                line = data[start..<end]
            } else {
                buffer.append(data[start..<end])
                line = buffer
                buffer = Data()
            }
            start = data.index(after: end)
            guard let packet = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed) else { continue }
            let event = packet as? [String: Any]
            if packet is NSNull || event?["payload"] is NSNull {
                current = Track()
                artworkID = nil
                emit(current)
                continue
            }
            guard let event, let payload = event["payload"] as? [String:Any] else { continue }
            let now = Date()
            let app = (payload["bundleIdentifier"] as? String) ?? (payload["clientBundleIdentifier"] as? String)
                ?? (payload["parentApplicationBundleIdentifier"] as? String)
            let same = app == nil || current.sourceID == nil || current.sourceID == app
            var track = (event["diff"] as? Bool == true && same) ? current : Track()
            if let app { track.sourceID = app }
            let prior = track.position(at: now)
            if let title = payload["title"], track.title != (title as? String ?? "") {
                track.artist = ""
                track.duration = 0
                track.cover = nil
                track.tint = .white
                track.elapsed = 0
                track.timestamp = now
            }
            if let value = payload["title"] { track.title = value as? String ?? "" }
            if let value = payload["artist"] { track.artist = value as? String ?? "" }
            if let value = payload["durationMicros"] {
                track.duration = Track.duration(seconds: (value as? Double ?? 0) / 1e6)
            }
            if let value = payload["elapsedTimeMicros"] {
                track.elapsed = Track.duration(seconds: (value as? Double ?? 0) / 1e6)
                track.timestamp = (payload["timestampEpochMicros"] as? Double).map {
                    Date(timeIntervalSince1970: $0 / 1e6)
                } ?? now
            } else if payload["playing"] != nil || payload["playbackRate"] != nil {
                track.elapsed = track.title == current.title ? prior : 0
                track.timestamp = now
            }
            if let value = payload["playing"] { track.playing = value as? Bool ?? false }
            if let rate = payload["playbackRate"] as? Double {
                // Invalid rates must not create a zero-interval timeline.
                track.rate = (0.01...100).contains(rate) ? rate : 1
                if payload["playing"] == nil { track.playing = rate > 0 }
            }
            if var encoded = payload["artworkData"] as? String {
                let id = encoded.withUTF8 { SHA256.hash(data: UnsafeRawBufferPointer($0)) }
                if id == artworkID, let cover = current.cover {
                    track.cover = cover
                    track.tint = current.tint
                } else {
                    track.cover = Self.thumbnail(encoded)
                    track.tint = track.cover.map(Self.dominant) ?? .white
                    artworkID = id
                }
            } else if payload["artworkData"] != nil {
                track.cover = nil
                track.tint = .white
            }
            if track.cover == nil { artworkID = nil }
            current = track
            emit(track)
        }
        guard start < data.endIndex, !discarding else { return }
        if data.endIndex - start > maximumLineBytes - buffer.count {
            // Drop the whole oversized record, even if a later chunk happens
            // to contain valid JSON. Resume at the next record boundary.
            buffer = Data()
            discarding = true
        } else {
            buffer.append(data[start...])
        }
    }

    private static func thumbnail(_ encoded: String) -> CGImage? {
        guard let bytes = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 120
        ] as CFDictionary)
    }

    static func dominant(_ image: CGImage) -> NSColor {
        let n = 24
        var pixels = [UInt8](repeating: 0, count: n*n*4)
        return pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n,
                    bitsPerComponent: 8, bytesPerRow: n*4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .white }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            var bins = [Int: (weight: CGFloat, offset: Int)]()
            for i in stride(from: 0, to: raw.count, by: 4) where raw[i+3] > 160 {
                let r = Int(raw[i]), g = Int(raw[i+1]), b = Int(raw[i+2])
                let high = max(r,g,b)
                guard high > 40 else { continue }
                let key = (r >> 5) * 64 + (g >> 5) * 8 + (b >> 5)
                let weight = CGFloat(high - min(r,g,b)) / 255 + 0.12
                bins[key] = ((bins[key]?.weight ?? 0) + weight, i)
            }
            guard let i = bins.values.max(by: { $0.weight < $1.weight })?.offset else { return .white }
            let r = CGFloat(raw[i]), g = CGFloat(raw[i+1]), b = CGFloat(raw[i+2])
            let divisor = min(max(r,g,b) / 0.86, 255)
            return NSColor(srgbRed:r/divisor, green:g/divisor, blue:b/divisor, alpha:1)
        }
    }
}

@MainActor
final class MediaController {
    var onChange: ((Track) -> Void)?
    private let output = PlaybackSources()
    private var outputID: String?
    private var reported = Track()
    private var process: Process?
    private var reader: FileHandle?
    private var commands: [ObjectIdentifier: Process] = [:]
    private var fallbackTokens: [NSObjectProtocol] = []
    private var streamStarted = -Double.infinity
    private var streamRetried = false
    private var retryTask: Task<Void, Never>?
    private var active = false
    private var generation = 0
    #if DIAGNOSTICS
    var streamGeneration: Int { generation }
    #endif
    private(set) var track = Track()

    private func adapter(_ arguments: [String]) -> Process? {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework")
        else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = [script.path, framework.path] + arguments
        task.standardInput = FileHandle.nullDevice
        return task
    }

    func start() {
        guard !active else { return }
        active = true
        output.changed = { [weak self] id in
            guard let self, self.active else { return }
            self.outputID = id
            self.publish(self.reported)
        }
        output.start()
        startStream()
    }

    private func startStream() {
        guard let task = adapter(["stream", "--micros", "--debounce=25"]) else { fallback(); return }
        task.qualityOfService = .utility
        task.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        let decoder = StreamDecoder()
        let token = generation
        task.standardOutput = pipe
        process = task
        reader = pipe.fileHandleForReading
        streamStarted = ProcessInfo.processInfo.systemUptime
        reader?.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            autoreleasepool {
                decoder.feed(data) { update in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == token, self.process != nil else { return }
                        self.publish(update)
                    }
                }
            }
        }
        task.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                let ranLong = ProcessInfo.processInfo.systemUptime - self.streamStarted >= 30
                self.fallback()
                // Allow a single delayed retry after a transient helper crash;
                // never loop on a permanently incompatible adapter.
                if self.active, ranLong, !self.streamRetried {
                    self.streamRetried = true
                    self.retryTask?.cancel()
                    self.retryTask = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        guard let self, self.active, self.process == nil else { return }
                        self.clearFallback()
                        self.startStream()
                    }
                }
            }
        }
        do { try task.run() } catch { fallback() }
    }

    private func clearFallback() {
        fallbackTokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        fallbackTokens.removeAll()
    }

    nonisolated static func fallbackDuration(name: String, info: [AnyHashable: Any]) -> Double {
        if let totalTime = info["Total Time"] as? Double {
            return Track.duration(seconds: totalTime / 1000)
        }
        if let raw = info["Duration"] as? Double {
            return Track.duration(seconds: name.hasPrefix("com.spotify.") && raw < 10_000 ? raw : raw / 1000)
        }
        return 0
    }

    private func publish(_ update: Track) {
        reported = update
        track = Track.resolved(update, output:outputID)
        onChange?(track)
    }

    // If the adapter exits, accept basic metadata from players that broadcast it.
    private func fallback() {
        reader?.readabilityHandler = nil
        reader = nil
        process = nil
        publish(Track())
        guard fallbackTokens.isEmpty else { return }
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            let token = DistributedNotificationCenter.default().addObserver(
                forName: .init(name), object: nil, queue: .main) { [weak self] note in
                    guard let info = note.userInfo, let state = info["Player State"] as? String else { return }
                    let title = info["Name"] as? String ?? ""
                    let artist = info["Artist"] as? String ?? ""
                    let duration = Self.fallbackDuration(name: name, info: info)
                    let rawElapsed = Track.duration(seconds: info["Playback Position"] as? Double ?? 0)
                    let elapsed = duration > 0 ? min(duration, rawElapsed) : rawElapsed
                    MainActor.assumeIsolated {
                        guard let self, self.active, self.process == nil else { return }
                        let id = name.hasPrefix("com.spotify.") ? "com.spotify.client" : "com.apple.Music"
                        self.publish(Track(title: title, artist: artist, playing: state == "Playing",
                                           duration: duration, elapsed: elapsed, sourceID: id))
                    }
                }
            fallbackTokens.append(token)
        }
    }

    func stop() {
        active = false
        retryTask?.cancel()
        retryTask = nil
        streamRetried = false
        streamStarted = -Double.infinity
        output.stop()
        outputID = nil
        reported = Track()
        generation += 1
        clearFallback()
        reader?.readabilityHandler = nil
        reader = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        for command in commands.values where command.isRunning { command.terminate() }
        commands.removeAll()
        track = Track()
    }

    enum Command: Int { case toggle = 2, next = 4, previous = 5 }
    func send(_ command: Command) { guard !track.sourceOnly else { return }; run(["send", String(command.rawValue)]) }
    func seek(_ position: Double) {
        guard !track.sourceOnly, position.isFinite, track.duration > 0 else { return }
        var updated = track
        updated.elapsed = max(0, min(track.duration, position))
        updated.timestamp = Date()
        run(["seek", String(Int64(updated.elapsed * 1e6))])
        publish(updated)
    }

    private func run(_ arguments: [String]) {
        guard active, let task = adapter(arguments) else { return }
        task.qualityOfService = .userInitiated
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        let id = ObjectIdentifier(task)
        commands[id] = task
        task.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.commands.removeValue(forKey: id) }
        }
        do { try task.run() } catch { commands.removeValue(forKey: id) }
    }
}
