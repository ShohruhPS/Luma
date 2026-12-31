import SwiftUI

struct Welcome: View {
    let finish: () -> Void
    @ViewState private var page = 0
    @ViewState private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private static let steps = [
        ("Meet your notch", "Move the pointer to the notch for a small peek. Click to open the player. Move away to tuck it back in.", "music.note"),
        ("Keep a file handy", "Drag a file toward the camera. Drop it on Shelf to keep it within reach, or choose AirDrop to pick a recipient.", "tray.fill"),
        ("Make Luma yours", "Click the capsule in the menu bar for timers, artwork glow and full-screen hiding. You can replay this tour there anytime.", "capsule.fill")
    ]
    var body: some View {
        let step = Self.steps[page]
        VStack(spacing: 0) {
            ZStack(alignment:.top) {
                LinearGradient(colors:[.indigo, .purple.opacity(0.65), .orange.opacity(0.57)],
                               startPoint:.topTrailing,endPoint:.bottomLeading)
                let size = CGSize(width:expanded ? 238 : 148,height:expanded ? 94 : 26)
                NotchShape(size:size,stretch:0,openness:expanded ? 0.85 : 0,hardware:CGSize(width:148,height:26))
                    .fill(.black)
                HStack(spacing:14) {
                    Image(systemName:step.2).font(.system(size:23,weight:.medium))
                        .foregroundStyle(page == 1 ? Color.mint : Color.white)
                    if page == 0 {
                        Image(systemName:"backward.fill")
                        Image(systemName:"pause.fill")
                        Image(systemName:"forward.fill")
                    } else { Text(page == 1 ? "Shelf  ·  AirDrop" : "Luma Settings").font(.headline) }
                }.foregroundStyle(.white).padding(.top,41)
                    .opacity(expanded ? 1 : 0).scaleEffect(expanded ? 1 : 0.8)
            }
            .frame(height:136).clipped().accessibilityHidden(true)
            Text(step.0).font(.system(size:25,weight:.bold)).padding(.top,22)
            Text(step.1).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .font(.system(size:14)).frame(height:74).padding(.horizontal,35)
            HStack {
                Button(page == 0 ? "Skip" : "Back") {
                    if page == 0 { finish() } else { page -= 1 }
                }.buttonStyle(.plain)
                Spacer()
                ForEach(0..<3) { index in
                    Circle().fill(index == page ? Color.primary : Color.secondary.opacity(0.3)).frame(width:6,height:6)
                }
                Spacer()
                Button(page == 2 ? "Done" : "Next") {
                    if page == 2 { finish() } else { page += 1 }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }.padding(24)
        }
        .frame(width:424)
        .task(id:page) {
            expanded = false
            if !reduce {
                do { try await Task.sleep(for:.milliseconds(125)) } catch { return }
            }
            withAnimation(reduce ? nil : Motion.expand) { expanded = true }
        }
    }
}
