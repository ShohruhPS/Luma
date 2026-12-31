import CoreAudio
import SwiftUI
import AVFAudio

extension Diagnostics {
    static func testOutput() async {
        let watcher = PlaybackSources()
        watcher.monitoredApps = [Bundle.main.bundleIdentifier!]
        var began = false, ended = false
        watcher.changed = { id in
            if id == Bundle.main.bundleIdentifier { began = true }
            if id == nil && began { ended = true }
        }
        watcher.start()
        defer { watcher.stop() }
        let engine = AVAudioEngine()
        let source = AVAudioSourceNode { _,_,_,buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                if let data = buffer.mData { memset(data,0,Int(buffer.mDataByteSize)) }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source,to:engine.mainMixerNode,format:nil)
        do { try engine.start() } catch { print("No output available", error); return }
        await wait(0.5)
        for id in AudioEvents.objects(kAudioHardwarePropertyProcessObjectList) ?? [] {
            if AudioEvents.number(id,kAudioProcessPropertyPID) == UInt32(getpid()) {
                print("Luma output", id, AudioEvents.string(id,kAudioProcessPropertyBundleID) ?? "none",AudioEvents.number(id,kAudioProcessPropertyIsRunningOutput),AudioEvents.number(id,kAudioProcessPropertyIsRunningInput))
            }
        }
        await wait(1.9)
        engine.stop()
        await wait(0.75)
        print("Silent Core Audio test. Began",began,"Ended",ended)
        precondition(began && ended)
        let filter = PlaybackSources()
        let telegram = "ru.keepcoder.Telegram"
        var events: [String?] = []
        filter.changed = { events.append($0) }
        filter.consider([telegram])
        await wait(2.25)
        filter.consider([])
        await wait(0.4)
        precondition(events.isEmpty)
        precondition(!Track.resolved(Track(playing:true,sourceID:telegram),output:nil).playing)
        precondition(Track.resolved(Track(title:"Named track",playing:true,sourceID:telegram),output:nil).playing)
        filter.consider([telegram])
        await wait(4.25)
        precondition(events == [telegram])
        filter.consider([])
        await wait(0.45)
        precondition(events == [telegram,nil])
        filter.stop()
        print("Telegram passed: short send sound suppressed, named track immediate, sustained fallback and stop")
    }
    static func checkEarbudLevels(_ control: NotchPanelController) async {
        let model = control.model
        let native = Headset.bluetoothLevels { $0 == "batteryPercentSingle" ? 70 : 0 }
        precondition(native.count == 1 && native[0].1 == 70)
        precondition(Headset.bluetoothLevels { _ in 0 }.isEmpty)
        precondition(Headset.bluetoothLevels { _ in 255 }.isEmpty)
        let values = ["batteryPercentLeft": 22, "batteryPercentRight": 88,
                      "batteryPercentCase": 14, "batteryPercentCombined": 55]
        precondition(Headset.bluetoothLevels { values[$0] }.map(\.1) == [22,88,14])
        precondition(Headset.bluetoothLevels { $0 == "batteryPercentCombined" ? 45 : nil }.first?.1 == 45)
        let raw = ["device_minorType":"Headset","device_address":"00:11:22:33:44:55"]
        let records = HeadphoneMonitor.records([["device_connected":[["Wireless Earbuds":raw]]]])
        var item = records[0].headset!
        item.levels = native
        let cached = HeadphoneMonitor.Record(name:item.name, address:item.address, connected:true, headset:item, earphones:true)
        let list = EarphoneStore.list(HeadphoneMonitor.merged(records, with: [cached]))
        precondition(list == [item])
        let off = HeadphoneMonitor.records([["device_not_connected":[[item.name:raw]]]])
        precondition(EarphoneStore.list(HeadphoneMonitor.merged(off, with:[cached])).first?.levels.isEmpty == true)
        var reads = 0
        let fallback = HeadphoneMonitor.fillingMissingLevels(records) {
            reads += 1
            return [item.address:["Battery":80]]
        }
        precondition(reads == 1 && fallback.first?.headset?.levels.first?.1 == 80)
        _ = HeadphoneMonitor.fillingMissingLevels(off + [cached]) { reads += 1; return [:] }
        precondition(reads == 1)
        let other = HeadphoneMonitor.fillingMissingLevels(records) { ["aabbccddeeff":["Battery":80]] }
        precondition(other.first?.headset?.levels.isEmpty == true)
        let store = EarphoneStore()
        store.simulateLoading()
        store.changed(item)
        store.simulate(EarphoneStore.list(records))
        precondition(store.current == item)
        store.simulateLoading()
        store.changed(off[0].headset!)
        store.simulate([item])
        precondition(store.current?.connected == false && store.current?.levels.isEmpty == true)
        precondition(store.hasRetriedMissing == false)
        store.simulate(EarphoneStore.list(records))
        precondition(store.hasRetriedMissing == false)
        store.simulate(EarphoneStore.list(records))
        precondition(store.hasRetriedMissing == true)
        store.changed(item)
        precondition(store.hasRetriedMissing == false)
        let withZero = raw.merging(["device_batteryLevelSingle":"0%"]) { _, value in value }
        precondition(Headset.parse(item.name, withZero)?.levels.first?.1 == 0)
        for value in [0,25,50,75,100] {
            precondition(NSImage(systemSymbolName:"battery.\(value)percent",accessibilityDescription:nil) != nil)
        }
        let live = await Task.detached(priority:.utility) {
            EarphoneStore.list(HeadphoneMonitor.report() ?? []).filter(\.connected).map { $0.levels.map(\.1) }
        }.value
        print("Connected headset percentages (no identifiers)",live)
        let recovered = await Task.detached(priority: .utility) {
            let empty = HeadphoneMonitor.bluetoothRecords().map { record in
                var device = record.headset
                device?.levels = []
                return HeadphoneMonitor.Record(name: record.name, address: record.address,
                    connected: record.connected, headset: device, earphones: true)
            }
            return HeadphoneMonitor.fillingMissingLevels(empty).filter(\.connected)
                .map { $0.headset?.levels.map(\.1) ?? [] }
        }.value
        print("After clearing the in-process readings", recovered)
        model.present(.device(records[0].headset!))
        await wait(0.43)
        let taps = model.feedbackLog.count
        let identity = model.noticeID
        var different = item
        different.address = "aabbccddeeff"
        model.updateDevice(different)
        precondition(model.notice != .device(different))
        model.updateDevice(item)
        await wait(0.45)
        precondition(model.notice == .device(item) && model.noticeID == identity && model.feedbackLog.count == taps)
        report(control, "earbud-battery")
        model.preferences.earphones.simulate(list)
        model.expand()
        await wait(0.56)
        precondition(model.page == .earphones && model.preferences.earphones.current == item)
        report(control, "earbud-tab")
        print("Earbud level sources, unavailable, zero, disconnected, duplicate name, alert and tab passed")
    }

    static func testActivities(_ c: NotchPanelController) async {
        let m = c.model
        let g = m.geometry
        let f = c.panel.frame
        let t = m.timer
        let earbuds = m.preferences.earphones
        let devices = EarphoneStore.list(HeadphoneMonitor.records([[
            "device_connected":[["AirPods Pro":["device_minorType":"Headset","device_address":"00:11:22:33:44:55",
                "device_vendorID":"0x004C","device_productID":"0x2024","device_batteryLevelLeft":"98%",
                "device_batteryLevelRight":"100%","device_batteryLevelCase":"14%"]]],
            "device_not_connected":[["Wireless Earbuds":["device_minorType":"Headset","device_address":"AA-BB-CC-DD-EE-FF"]],
                                    ["Laptop":["device_minorType":"Laptop Computer","device_address":"00:00:00:00:00:02"]]]
        ]]))
        precondition(devices.count == 2 && devices[0].connected && devices[0].style == .pro)
        precondition(!devices[1].connected && devices[1].style == .buds && devices[1].address == "aabbccddeeff")
        earbuds.simulate(devices)
        m.present(.device(devices[1]))
        await wait(0.6)
        report(c,"short")
        m.pointer(true)
        precondition(m.state == .notice)
        m.expand()
        await wait(0.6)
        precondition(m.page == .earphones && earbuds.current == devices[1])
        report(c,"reconnect")
        m.navigate(-1)
        await wait(0.5)
        precondition(earbuds.current == devices[0])
        report(c,"connected")
        earbuds.simulate(devices,after:devices[0])
        precondition(earbuds.error != nil)
        await wait(0.25)
        report(c,"failed")
        var disconnected = devices[0]
        disconnected.connected = false
        disconnected.levels = []
        earbuds.simulate([disconnected],after:devices[0])
        precondition(earbuds.error == nil && earbuds.current == disconnected)
        earbuds.simulate([])
        await wait(0.4)
        report(c,"empty-tab")
        m.dismiss()
        m.pointer(false)
        await wait(0.55)
        precondition(c.panel.frame == f)
        print("Earbud tab passed: device filtering, click alert, page selection, wrap, failure, disconnect, empty")
        if ProcessInfo.processInfo.environment["LUMA_EAR"] == "1" {
            earbuds.refresh()
            for _ in 0..<120 where earbuds.busy { await wait(0.05) }
            print("Real paired audio entries",earbuds.devices.count, "read completed", !earbuds.busy && earbuds.error == nil)
            return
        }
        t.changed = { [weak m] in m?.timerChanged($0) }
        defer { t.changed = nil }
        let active = Track(title:"After the Rain",artist:"Mira Lane",playing:true,duration:220)
        let telegram = Track.resolved(Track(title:"Paused player",playing:false), output:"ru.keepcoder.Telegram")
        precondition(telegram.sourceOnly && telegram.playing && telegram.duration == 0 && telegram.title.contains("Telegram"))
        precondition(Track.resolved(active,output:"ru.keepcoder.Telegram").title == active.title)
        precondition(Track.resolved(Track(playing:true),output:nil).title == "Playing audio")
        let decoder = StreamDecoder()
        let spotify = StreamDecoder()
        let events = Data("""
        {"payload":{"bundleIdentifier":"com.spotify.client","playing":true,"title":"Test song","durationMicros":80000000}}
        {"diff":true,"payload":{"playing":false,"elapsedTimeMicros":18000000}}
        {"diff":true,"payload":{"playing":true}}

        """.utf8)
        var states: [Track] = []
        spotify.feed(events) { states.append($0) }
        precondition(states.count == 3)
        for (i, state) in states.enumerated() {
            let card = Track.resolved(state,output:"com.spotify.client")
            precondition(card.playing == (i != 1) && !card.sourceOnly && card.title == "Test song")
        }
        for output: String? in ["com.spotify.client",nil] {
            let card = Track.resolved(states[1],output:output)
            precondition(!card.playing && card.duration == 80 && card.elapsed == 18 && card.title == "Test song")
        }
        precondition(Track.resolved(states[1],output:"ru.keepcoder.Telegram").sourceOnly)
        let webkit = Track(title: "Video", playing: false, sourceID: "com.apple.WebKit.GPU")
        precondition(!Track.resolved(webkit, output: "com.apple.Safari").sourceOnly)
        precondition(MediaController.fallbackDuration(name: "com.apple.Music.playerInfo", info: ["Total Time": 215000.0]) == 215)
        precondition(MediaController.fallbackDuration(name: "com.spotify.client.PlaybackStateChanged", info: ["Duration": 215.0]) == 215)
        precondition(MediaController.fallbackDuration(name: "com.spotify.client.PlaybackStateChanged", info: ["Duration": 215000.0]) == 215)
        print("Spotify pause passed with lingering output, stream stop, resume and Telegram takeover")
        var frames: [Track] = []
        let data = Data("""
        {"payload":{"title":"Song","playbackRate":1,"bundleIdentifier":"a"}}
        {"diff":true,"payload":{"bundleIdentifier":"b","playing":true}}
        {"payload":null}

        """.utf8)
        decoder.feed(data) { frames.append($0) }
        precondition(frames.count == 3 && frames[0].playing && frames[1].title.isEmpty && !frames[2].playing)
        let split = Data("""
        {"payload":{"title":"Café ☀️","playing":true}}
        {"diff":true,"payload":{"elapsedTimeMicros":5500000}}
        invalid
        null

        """.utf8)
        for width in [1, 3, 16, 79, split.count] {
            let stream = StreamDecoder()
            var events: [Track] = []
            for start in stride(from:0,to:split.count,by:width) {
                stream.feed(split[start..<min(start + width,split.count)]) { events.append($0) }
            }
            precondition(events.count == 3 && events[0].title == "Café ☀️")
            precondition(events[1].playing && events[1].elapsed == 5.5 && !events[2].playing)
        }
        m.update(telegram)
        await wait(0.5)
        m.expand()
        await wait(0.65)
        report(c,"telegram")
        m.update(active)
        await wait(0.4)
        var updates = 0
        let token = m.objectWillChange.sink { updates += 1 }
        var position = active
        position.elapsed = 44
        m.update(position)
        precondition(updates > 0 && m.track.elapsed == 44)
        token.cancel()
        report(c,"music")
        m.select(.timer)
        await wait(0.55)
        report(c,"timer")
        t.minutes = 37
        t.start()
        m.dismiss()
        await wait(0.68)
        precondition(m.state == .timer && t.active && t.length == 2220)
        report(c,"countdown")
        t.pauseOrResume()
        precondition(t.deadline == nil && t.paused != nil)
        m.expand()
        await wait(0.6)
        precondition(m.page == .timer)
        report(c,"paused")
        t.pauseOrResume()
        precondition(t.deadline != nil && t.paused == nil)
        t.cancel()
        m.dismiss()
        await wait(0.75)
        precondition(m.state == .live)
        t.begin(seconds:0.3)
        await wait(0.85)
        precondition(!t.active && m.notice == .finished)
        report(c,"done")
        let monitor = FocusChanges()
        monitor.start { m.present($0) }
        monitor.received(true)
        await wait(0.55)
        precondition(m.notice == .focus(true))
        report(c,"focus")
        monitor.stop()
        m.present(.meeting("Weekly design review",Date().addingTimeInterval(300)))
        await wait(0.55)
        report(c,"meeting")
        let priorMeetings = m.preferences.meetings
        m.preferences.meetings = true
        m.expand()
        m.present(.meeting("Deferred meeting", Date().addingTimeInterval(300)))
        precondition(m.state == .open)
        m.dismiss()
        await wait(0.2)
        precondition(m.notice == .meeting("Deferred meeting", m.notice.flatMap { if case .meeting(_, let d) = $0 { return d } else { return nil } } ?? .distantPast))
        m.preferences.meetings = priorMeetings
        m.clearDisabledAlerts()
        let items: [(String,Headset.Style,String)] = [("0x200F",.classic,"classic"),("0x2024",.pro,"pro"),
            ("0x201B",.modern,"modern"),("0x201F",.max,"max"),("0x2011",.buds,"buds")]
        for (pid,expected,label) in items {
            let item = Headset.parse(expected == .buds ? "Wireless Earbuds" : "AirPods",["device_vendorID":"0x004C",
                "device_productID":pid, "device_batteryLevelLeft":"93%", "device_batteryLevelRight":"100%",
                "device_batteryLevelCase":"14%"])!
            precondition(item.style == expected && item.levels.count == 3)
            m.present(.device(item))
            await wait(0.62)
            checkSize(c,g.size(.notice,hovering:false))
            report(c,label)
        }
        precondition(Headset.parse("AirPods",["device_vendorID":"0x005D","device_productID":"0x200F"])?.style == .buds)
        precondition(Headset.parse("AirPods",[:])?.style == .buds)
        precondition(Headset.parse("Speaker",["device_minorType":"Loudspeaker"]) == nil)
        m.present(.device(Headset(name:"A pair of wireless earbuds with a very long name",style:.buds,connected:false)))
        await wait(0.5)
        report(c,"disconnected")
        await wait(3.1)
        precondition(m.state == .live && c.panel.frame == f)
        t.begin(seconds:0.2)
        m.beginSpaceSwipe()
        await wait(0.45)
        precondition(!t.active && m.state == .idle)
        m.finishSpaceSwipe()
        precondition(m.notice == .finished && m.state == .notice)
        t.begin(seconds:0.2)
        m.show(HUDValue(kind:.volume, level:0.4))
        await wait(0.45)
        precondition(m.notice == .finished && m.state == .notice)
        print("Activity checks passed: output fallback, source changes, timer, Focus, meetings, device recognition, battery levels, auto-return")
    }
}
