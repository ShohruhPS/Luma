import SwiftUI

struct EarphoneButton: View {
    let model: IslandModel
    var size: CGFloat = 15
    var body: some View {
        Button { model.select(.earphones) } label: {
            Image(systemName: "headphones").font(.system(size:size, weight:.medium))
                .foregroundStyle(.white.opacity(0.68))
                .frame(width:size == 15 ? 30 : 19,height:size == 15 ? 30 : 19)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Earbuds").help("Earbuds")
    }
}

struct EarphoneSummary: View {
    let item: Headset
    let ready: Bool
    var body: some View {
        HStack(spacing:10) {
            ProductArt(style:item.style,ready:ready).id(item.style)
                .frame(width:62,height:50).opacity(item.connected ? 1 : 0.72)
            VStack(alignment:.leading,spacing:4) {
                Text(item.name).font(.system(size:14,weight:.semibold)).truncationMode(.middle)
                if item.levels.isEmpty {
                    Text(item.connected ? "Connected" : "Disconnected")
                        .font(.system(size:12,weight:.medium))
                        .foregroundStyle(item.connected ? .green : .secondary)
                } else {
                    HStack(spacing:7) {
                        if item.connected, item.levels.count == 1, item.levels[0].0 == "Battery" {
                            Text("Connected").foregroundStyle(.green)
                        }
                        ForEach(item.levels, id: \.0) { level in
                            HStack(spacing:2) {
                                if level.0 == "Battery" {
                                    Image(systemName: batteryIcon(level.1))
                                        .accessibilityLabel("Battery")
                                        .foregroundStyle(level.1 <= 15 ? .orange : .green)
                                } else {
                                    Text(level.0).foregroundStyle(.secondary)
                                }
                                Text("\(level.1)%").monospacedDigit()
                                    .contentTransition(.numericText(value: Double(level.1)))
                                    .foregroundStyle(level.1 <= 15 ? .orange : .green)
                                    .animation(.easeOut(duration: 0.15), value: level.1)
                            }
                        }
                    }.font(.system(size:11,weight:.medium)).minimumScaleFactor(0.76)
                }
            }
        }.lineLimit(1)
    }

    private func batteryIcon(_ value: Int) -> String {
        let step = min(4, max(0, (value + 12) / 25))
        return "battery.\(step * 25)percent"
    }
}

struct EarphonePage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var store: EarphoneStore
    @ViewState private var ready = false
    private var g: NotchGeometry { model.geometry }
    private func settings() {
        guard let url = URL(string:"x-apple.systempreferences:com.apple.BluetoothSettings") else { return }
        NSWorkspace.shared.open(url)
        model.dismiss()
    }
    var body: some View {
        VStack(spacing:6) {
            ZStack {
                HStack(spacing:6) {
                    Text("Earbuds").fontWeight(.semibold)
                    if store.devices.count > 1, let i = store.devices.firstIndex(where: { $0.address == store.selected }) {
                        Text("\(i+1)/\(store.devices.count)").monospacedDigit()
                            .foregroundStyle(.secondary).font(.system(size:11,weight:.medium))
                    }
                }
                HStack(spacing:0) {
                    Button {
                        if model.preferences.media { model.select(.music) }
                        else if model.shelf.hasItems { model.select(.files) }
                        else { model.select(.timer) }
                    } label: {
                        Image(systemName:model.preferences.media ? "music.note" : "chevron.backward")
                            .frame(width:28,height:22).contentShape(Rectangle())
                    }.accessibilityLabel(model.preferences.media ? "Now Playing" : "Back")
                    Spacer()
                    Button(action:settings) {
                        Image(systemName:"gearshape").frame(width:28,height:22).contentShape(Rectangle())
                    }.accessibilityLabel("Bluetooth Settings").help("Bluetooth Settings")
                }.foregroundStyle(.white.opacity(0.75))
            }.frame(height:22)
            if let device = store.current {
                ZStack {
                    EarphoneSummary(item:device,ready:ready)
                        .frame(maxWidth:218).id(device.address)
                        .transition(.opacity.combined(with:.scale(scale:0.93)))
                    if store.devices.count > 1 {
                        HStack {
                            arrow(-1)
                            Spacer()
                            arrow(1)
                        }.disabled(store.busy)
                    }
                }.frame(height:56).animation(Motion.hover,value:device.address)
                if let error = store.error {
                    HStack(spacing:9) {
                        Text(error).foregroundStyle(.secondary)
                        Button("Retry") { store.toggle(device) }.foregroundStyle(.blue)
                        Button("Settings",action:settings).foregroundStyle(.blue)
                    }.frame(height:30)
                } else {
                    Button { store.toggle(device) } label: {
                        Text(store.busy ? "Checking…" : (device.connected ? "Disconnect" : "Connect"))
                            .fontWeight(.semibold).frame(width:126,height:29)
                            .foregroundStyle(device.connected ? Color.white : Color.cyan)
                            .background(device.connected ? Color.white.opacity(0.14) : Color.cyan.opacity(0.17),in:Capsule())
                    }.disabled(store.busy).frame(height:30)
                }
            } else {
                VStack(spacing:5) {
                    Image(systemName:"headphones").font(.system(size:22)).foregroundStyle(.secondary)
                    Text(store.busy ? "Checking devices…" : (store.error ?? "No paired earbuds"))
                        .foregroundStyle(.secondary)
                }.frame(height:56)
                Button("Bluetooth Settings",action:settings)
                    .frame(height:30).foregroundStyle(.cyan)
            }
        }
        .buttonStyle(.plain).lineLimit(1).font(.system(size:13,weight:.medium)).foregroundStyle(.white)
        .padding(.horizontal,24).padding(.top,g.cutout.height).padding(.bottom,10)
        .frame(width:g.open.width,height:g.open.height)
        .modifier(Bloom(hidden:!ready)).animation(Motion.expand.delay(0.03),value:ready)
        .onAppear { store.opened(); ready = true }
        .onDisappear { store.closed() }
    }
    private func arrow(_ n: Int) -> some View {
        Button { store.cycle(n) } label: {
            Image(systemName:n < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size:12,weight:.semibold))
                .frame(width:24,height:24).background(.white.opacity(0.1),in:Circle())
                .frame(width:28,height:40).contentShape(Rectangle())
        }.accessibilityLabel(n < 0 ? "Previous device" : "Next device")
    }
}
