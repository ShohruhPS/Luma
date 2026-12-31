import SwiftUI

struct TimerSettings: View {
    @ObservedObject var timer: Countdown
    @ViewState private var input = ""
    var body: some View {
        HStack {
            if timer.active {
                Remaining(timer:timer).font(.system(size:18,weight:.semibold,design:.rounded))
                Spacer()
                Button(timer.paused == nil ? "Pause" : "Resume") { timer.pauseOrResume() }
                Button("Cancel") { timer.cancel() }
            } else {
                TextField("Minutes",text:$input).labelsHidden().frame(width:65)
                    .onSubmit { start() }
                    .onAppear { input = String(timer.minutes) }
                    .onChange(of: timer.minutes) { _, value in input = String(value) }
                Text("minutes")
                Spacer()
                Button("Start Timer") { start() }.disabled(!valid)
            }
        }
    }
    private var valid: Bool { (1...10080).contains(Int(input) ?? 0) }
    private func start() {
        guard valid, let minutes = Int(input) else { return }
        timer.minutes = minutes
        timer.start()
    }
}

private struct Remaining: View {
    @ObservedObject var timer: Countdown
    var body: some View {
        if let deadline = timer.deadline {
            Text(timerInterval: Date.distantPast...deadline, countsDown:true).monospacedDigit()
        } else {
            Text(timer.stamp(Date())).monospacedDigit()
        }
    }
}

struct TimerWings: View {
    @ObservedObject var timer: Countdown
    let g: NotchGeometry
    var body: some View {
        let wing = (g.batteryWidth-g.cutout.width)/2
        HStack(spacing:0) {
            Image(systemName:timer.paused == nil ? "timer" : "pause.fill")
                .font(.system(size:15,weight:.medium)).frame(width:wing)
            Color.clear.frame(width:g.cutout.width)
            Remaining(timer:timer).font(.system(size:12,weight:.semibold,design:.rounded))
                .lineLimit(1).minimumScaleFactor(0.65).multilineTextAlignment(.center)
                .padding(.trailing,6).frame(width:wing)
        }
        .foregroundStyle(.orange)
        .frame(height:g.cutout.height)
    }
}

struct TimerPage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var timer: Countdown
    @ViewState private var ready = false
    var body: some View {
        VStack(spacing:9) {
            HStack {
                Button { model.select(.music) } label: { Image(systemName:"music.note") }
                    .disabled(!model.preferences.media).accessibilityLabel("Now Playing")
                Spacer()
                Text("Timer").font(.system(size:12,weight:.semibold))
                Spacer()
                if model.preferences.headphones { EarphoneButton(model:model, size:13) }
                if model.shelf.hasItems {
                    Button { model.select(.files) } label: { Image(systemName:"tray.fill") }.accessibilityLabel("File Shelf")
                } else if !model.preferences.headphones {
                    Image(systemName:"timer").foregroundStyle(.orange)
                }
            }.frame(height:18).foregroundStyle(.white.opacity(0.8))
            if timer.active {
                Remaining(timer:timer).multilineTextAlignment(.center).lineLimit(1)
                    .font(.system(size:31,weight:.medium,design:.rounded)).foregroundStyle(.orange)
                HStack(spacing:16) {
                    pill("Cancel", .gray) { timer.cancel() }
                    pill(timer.paused == nil ? "Pause" : "Resume", .orange) { timer.pauseOrResume() }
                }
            } else {
                HStack(spacing:15) {
                    Button { timer.minutes = max(1,timer.minutes-1) } label: {
                        Image(systemName:"minus.circle.fill").frame(width:28,height:30)
                    }.buttonRepeatBehavior(.enabled).accessibilityLabel("One minute less")
                    Text("\(timer.minutes) min").monospacedDigit().frame(minWidth:103)
                    Button { timer.minutes = min(10080,timer.minutes+1) } label: {
                        Image(systemName:"plus.circle.fill").frame(width:28,height:30)
                    }.buttonRepeatBehavior(.enabled).accessibilityLabel("One minute more")
                }.font(.system(size:21,weight:.semibold,design:.rounded)).frame(height:37)
                HStack(spacing:9) {
                    ForEach([5,15,25,45], id:\.self) { n in
                        Button("\(n)m") { timer.minutes = n }
                            .foregroundStyle(timer.minutes == n ? Color.orange : .white.opacity(0.75))
                            .frame(width:33,height:26)
                    }
                    pill("Start", .orange) { timer.start(); model.dismiss() }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white).font(.system(size:13,weight:.medium))
        .padding(.horizontal,28).padding(.top,model.geometry.cutout.height+5).padding(.bottom,14)
        .frame(width:model.geometry.open.width,height:model.geometry.open.height)
        .modifier(Bloom(hidden:!ready)).animation(Motion.expand.delay(0.03),value:ready)
        .onAppear { ready = true }
    }
    private func pill(_ text:String, _ color:Color, perform:@escaping ()->Void) -> some View {
        Button(action:perform) {
            Text(text).foregroundStyle(color == .gray ? .white : color)
                .frame(width:88,height:30).background(color.opacity(0.21),in:Capsule())
        }
    }
}

struct ActivityCard: View {
    let notice: Notice
    let g: NotchGeometry
    @ViewState private var ready = false
    var body: some View {
        HStack(spacing:13) {
            switch notice {
            case .device(let item):
                EarphoneSummary(item:item,ready:ready).offset(y:-2)
            case .focus(let enabled):
                details("moon.fill", .indigo, enabled.map { $0 ? "Focus on" : "Focus off" } ?? "Focus changed", "macOS Focus")
            case .meeting(let title, let date):
                details("calendar",.pink,title,"Upcoming  ·  " + date.formatted(date:.omitted,time:.shortened))
            case .finished:
                details("timer", .orange,"Time’s up","Timer complete")
            }
            if case .device = notice {} else { Spacer(minLength:0) }
        }
        .lineLimit(1).foregroundStyle(.white).padding(.horizontal,24).padding(.top,g.cutout.height)
        .padding(.bottom,6).frame(width:306,height:g.cutout.height+66)
        .modifier(Bloom(hidden:!ready)).animation(Motion.expand.delay(0.03),value:ready)
        .onAppear { ready = true }
    }
    @ViewBuilder private func details(_ icon:String,_ color:Color,_ title:String,_ subtitle:String) -> some View {
        Image(systemName:icon).font(.system(size:20,weight:.medium)).foregroundStyle(color)
            .frame(width:42,height:42).background(color.opacity(0.23),in:Circle())
            .scaleEffect(ready ? 1 : 0.6).animation(Motion.expand.delay(0.05),value:ready)
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.system(size:14,weight:.semibold))
            Text(subtitle).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
        }
    }
}

struct ProductArt: View {
    let style: Headset.Style
    let ready: Bool
    @ViewState private var pair: [CGImage] = []

    private func loadPair() {
        guard style != .buds, style != .max, pair.isEmpty,
              let url = Bundle.main.url(forResource:"Earbuds", withExtension:"png"),
              let source = CGImageSourceCreateWithURL(url as CFURL,nil),
              let atlas = CGImageSourceCreateImageAtIndex(source,0,nil) else { return }
        let x = style == .pro ? atlas.width / 2 : 0
        let y = style == .modern ? atlas.height / 2 : 0
        let w = atlas.width / 4
        pair = [0,1].compactMap { i in
            atlas.cropping(to:CGRect(x:x + i*w,y:y,width:w,height:atlas.height/2))
        }
    }
    var body: some View {
        if style == .max {
            MaxHeadphones().scaleEffect(ready ? 1 : 0.7).animation(Motion.expand, value: ready)
        } else {
            HStack(spacing:0) {
                ForEach(0..<2,id:\.self) { i in
                    Group {
                        if style == .buds {
                            GenericBud().scaleEffect(x:i == 0 ? 1 : -1,y:1)
                        } else if pair.count == 2 {
                            Image(decorative:pair[i],scale:2).resizable()
                                .frame(width:30,height:60)
                        } else {
                            Color.clear.frame(width:30,height:60)
                        }
                    }
                    .rotationEffect(.degrees(ready ? 0 : (i == 0 ? -18 : 18)))
                    .offset(y:ready ? 0 : -14)
                    .animation(Motion.expand.delay(i == 0 ? 0.035 : 0.075),value:ready)
                }
            }.onAppear { loadPair() }
        }
    }
}

private struct GenericBud: View {
    var body: some View {
        ZStack {
            Capsule().fill(.gray.gradient).frame(width:12,height:15).offset(x:8,y:6)
            RoundedRectangle(cornerRadius:11,style:.continuous)
                .fill(LinearGradient(colors:[.white,.gray,.black],startPoint:.topLeading,endPoint:.bottomTrailing))
                .frame(width:23,height:30).overlay {
                    Capsule().fill(.black.opacity(0.75)).frame(width:16,height:22)
                        .overlay { Circle().fill(.white).frame(width:3,height:3) }
                }.rotationEffect(.degrees(25)).offset(x:-2)
        }.frame(width:31,height:42)
    }
}

private struct MaxHeadphones: View {
    var body: some View {
        ZStack {
            Path { path in
                path.move(to:CGPoint(x:6,y:29))
                path.addCurve(to: CGPoint(x:44,y:29), control1:CGPoint(x:1,y:-6),control2:CGPoint(x:49,y:-6))
            }
            .stroke(LinearGradient(colors:[.white,.gray,.white], startPoint:.top,endPoint:.bottom),
                    style: StrokeStyle(lineWidth:4,lineCap:.round))
            ForEach([false,true],id:\.self) { right in
                ZStack {
                    RoundedRectangle(cornerRadius:6).fill(.gray).frame(width:9,height:22)
                        .offset(x:right ? -6 : 6)
                    RoundedRectangle(cornerRadius:7)
                        .fill(LinearGradient(colors:[.white,Color(white:0.75),.gray],startPoint:.topLeading,endPoint:.bottomTrailing))
                        .frame(width:13,height:24)
                }.rotationEffect(.degrees(right ? -12 : 12)).offset(x:right ? 18 : -18,y:9)
            }
        }.frame(width:50,height:48)
    }
}
