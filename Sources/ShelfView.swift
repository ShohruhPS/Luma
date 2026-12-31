import SwiftUI

struct DropZones: View {
    @ObservedObject var model: IslandModel
    @ViewState private var ready = false

    var body: some View {
        HStack(spacing: 10) {
            card(.shelf, "Shelf", "tray.and.arrow.down")
            card(.airDrop, "AirDrop", "airplayaudio")
        }
        .padding(.horizontal, 22)
        .padding(.top, model.geometry.cutout.height + 8)
        .padding(.bottom, 18)
        .frame(width: model.geometry.open.width, height: model.geometry.open.height)
        .onAppear { ready = true }
    }

    private func card(_ zone: ShelfZone, _ label: String, _ icon: String) -> some View {
        let active = model.zone == zone
        let tint: Color = zone == .airDrop ? Color(red: 0.30, green: 0.69, blue: 1) : .white
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        return VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 25, weight: .medium))
                .foregroundStyle(tint).shadow(color: tint.opacity(active ? 0.55 : 0.1), radius: 10)
                .scaleEffect(active ? 1.09 : 1)
            Text(label).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(active ? 1 : 0.82))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(tint.opacity(active ? 0.13 : 0.045)))
        .overlay(shape.stroke(active ? tint.opacity(0.65) : Color.white.opacity(0.12),
                              style: StrokeStyle(lineWidth: 1, dash: zone == .shelf ? [5, 4] : [])))
        .animation(Motion.hover, value: active)
        .modifier(Bloom(hidden: !ready))
        .animation(Motion.expand.delay(zone == .shelf ? 0.03 : 0.05), value: ready)
    }
}

struct ShelfView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var shelf: ShelfManager
    @ViewState private var offset = 0
    @ViewState private var ready = false
    private var start: Int { min(offset, max(0, (shelf.urls.count - 1) / 3 * 3)) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("Shelf").font(.system(size: 13, weight: .semibold))
                if shelf.urls.count > 3 {
                    Button { offset = start - 3 } label: { Image(systemName: "chevron.left") }
                        .disabled(start == 0).accessibilityLabel("Previous files")
                    Text("\(start / 3 + 1)/\((shelf.urls.count + 2) / 3)").monospacedDigit()
                    Button { offset = start + 3 } label: { Image(systemName: "chevron.right") }
                        .disabled(start + 3 >= shelf.urls.count).accessibilityLabel("Next files")
                }
                Spacer(minLength: 0)
                if shelf.hasItems {
                    if model.preferences.headphones { EarphoneButton(model:model, size:12) }
                    Button("AirDrop All") { model.shareShelf() }.foregroundStyle(Color.blue)
                    Button("Clear") { model.clearFiles() }.foregroundStyle(.white.opacity(0.7))
                }
            }
            .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).frame(height: 19)
            HStack(spacing: 10) {
                ForEach(Array(shelf.urls.dropFirst(start).prefix(3)), id: \.self) { url in
                    ShelfTile(url: url) { model.removeFile(url) }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, model.geometry.cutout.height + 5)
        .padding(.bottom, 19)
        .frame(width: model.geometry.open.width, height: model.geometry.open.height)
        .modifier(Bloom(hidden: !ready))
        .animation(Motion.expand.delay(0.03), value: ready)
        .onAppear { ready = true }
        .onChange(of: shelf.urls.count) { _, _ in offset = start }
    }
}

private struct ShelfTile: View {
    let url: URL
    let remove: () -> Void
    @StateObject private var preview = ShelfPreview()
    @ViewState private var hover = false

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(.white.opacity(hover ? 0.12 : 0.065))
                if let image = preview.image {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                } else {
                    Image(systemName: "doc.fill").font(.system(size: 29)).foregroundStyle(.secondary)
                }
            }
            .frame(height: 57)
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.system(size: 10))
        }
        .frame(width: 84)
        .overlay(FileDragHandle(url: url, image: preview.image))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .gray).font(.system(size: 15))
                        .frame(width: 21, height: 21)
                }.buttonStyle(.plain).accessibilityLabel("Remove " + url.lastPathComponent)
            }
        }
        .onHover { hover = $0 }
        .help(url.lastPathComponent)
        .onAppear { preview.load(url) }
        .onDisappear { preview.cancel() }
    }
}

struct ShelfPages: View {
    @ObservedObject var model: IslandModel
    var body: some View {
        HStack(spacing: 0) {
            dot(.music, "Now Playing")
            dot(.files, "File Shelf")
        }.padding(.bottom, 1)
    }
    private func dot(_ page: IslandPage, _ label: String) -> some View {
        Button { model.select(page) } label: {
            Circle().fill(.white.opacity(model.page == page ? 0.94 : 0.28))
                .frame(width: 5, height: 5).frame(width: 16, height: 15)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

private struct FileDragHandle: NSViewRepresentable {
    let url: URL
    let image: NSImage?
    func makeNSView(context: Context) -> FileDragView { FileDragView() }
    func updateNSView(_ view: FileDragView, context: Context) {
        view.url = url
        view.thumbnail = image
    }
}

final class FileDragView: NSView, NSDraggingSource {
    var url: URL?
    var thumbnail: NSImage?
    private var anchor: CGPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { anchor = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { anchor = nil }
    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        guard let anchor, hypot(point.x - anchor.x, point.y - anchor.y) >= 3, let url else { return }
        self.anchor = nil
        let item = Self.item(url, at: convert(point, from: nil), image: thumbnail)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    static func item(_ url: URL, at point: CGPoint, image: NSImage?) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44),
                              contents: image ?? NSWorkspace.shared.icon(forFile: url.path))
        return item
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        (window?.contentView as? IslandHost)?.controller?.dragFinished()
    }
}
