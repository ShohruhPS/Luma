import SwiftUI

struct BatteryHUDView: View {
    let reading: BatteryReading
    let geometry: NotchGeometry
    @ViewState private var revealed = false

    var body: some View {
        let wing = (geometry.batteryWidth - geometry.cutout.width) / 2
        let low = !reading.pluggedIn && reading.percent <= 15
        let color: Color = reading.pluggedIn ? .green : low && reading.percent <= 10 ? .red : .orange
        HStack(spacing: 0) {
            Image(systemName: reading.pluggedIn ? "bolt.fill" : low ? "exclamationmark.triangle.fill" : "powerplug.fill")
                .font(.system(size: 14, weight: .semibold))
                .scaleEffect(revealed ? 1 : 0.35)
                .animation(Motion.expand, value: revealed)
                .frame(width: wing)
            Color.clear.frame(width: geometry.cutout.width)
            HStack(spacing: 3) {
                Text("\(reading.percent)%").monospacedDigit()
                    .font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 2.5).strokeBorder(color.opacity(0.65), lineWidth: 1)
                        .frame(width: 15, height: 9)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1)
                                .frame(width: revealed ? 11 * CGFloat(reading.percent) / 100 : 0, height: 5)
                                .padding(.leading, 2)
                                .animation(Motion.expand, value: revealed)
                                .animation(Motion.hover, value: reading.percent)
                        }
                    Capsule().frame(width: 1.5, height: 4)
                }
            }
            .padding(.trailing, 7).frame(width: wing)
        }
        .foregroundStyle(color)
        .frame(height: geometry.cutout.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.pluggedIn ? "Power connected" : low ? "Low battery" : "On battery")
        .accessibilityValue("\(reading.percent)%")
        .onAppear { revealed = true }
    }
}
