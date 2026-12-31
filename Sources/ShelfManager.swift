import AppKit
import QuickLookThumbnailing

enum ShelfZone { case shelf, airDrop }
enum IslandPage { case music, files, drop, timer, earphones }

@MainActor
final class ShelfManager: NSObject, ObservableObject, NSSharingServiceDelegate {
    @Published private(set) var urls: [URL] = []
    private var service: NSSharingService?
    var hasItems: Bool { !urls.isEmpty }

    static func files(on board: NSPasteboard) -> [URL] {
        let items = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (items as? [URL] ?? []).filter(\.isFileURL)
    }

    func add(_ incoming: [URL]) {
        var seen = Set(urls.map(\.standardizedFileURL))
        let additions = incoming.filter { $0.isFileURL && seen.insert($0.standardizedFileURL).inserted }
        if !additions.isEmpty { urls.append(contentsOf: additions) }
    }

    func remove(_ url: URL) { urls.removeAll { $0 == url } }
    func clear() { urls.removeAll() }

    func disable() {
        clear()
        service?.delegate = nil
        service = nil
    }

    func airDrop(_ files: [URL]) -> Bool {
        guard !files.isEmpty, files.allSatisfy(\.isFileURL),
              let share = NSSharingService(named: .sendViaAirDrop),
              share.canPerform(withItems: files) else { return false }
        service?.delegate = nil
        service = share
        share.delegate = self
        share.perform(withItems: files)
        return true
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        endSharing(sharingService)
    }
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        endSharing(sharingService)
    }
    private func endSharing(_ completed: NSSharingService) {
        guard completed === service else { return }
        completed.delegate = nil
        service = nil
    }
}

// One request per visible tile. Neither thumbnails nor requests live in the shelf.
@MainActor
final class ShelfPreview: ObservableObject {
    @Published private(set) var image: NSImage?
    private var generation = 0
    private var request: QLThumbnailGenerator.Request?

    func load(_ url: URL) {
        cancel()
        let job = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 48, height: 48),
                                               scale: 2, representationTypes: [.thumbnail, .icon])
        request = job
        let token = generation
        QLThumbnailGenerator.shared.generateBestRepresentation(for: job) { [weak self] result, _ in
            let bitmap = result?.cgImage
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let small = bitmap.flatMap(Self.bounded)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.request = nil
                    if let small {
                        // Explicitly retain a single bounded bitmap. Avoid an
                        // extra Retina representation for provider icons.
                        let bitmap = NSBitmapImageRep(cgImage: small)
                        let icon = NSImage(size: bitmap.size)
                        icon.addRepresentation(bitmap)
                        self.image = icon
                    }
                }
            }
        }
    }

    // Some Quick Look providers return a larger representation than requested.
    nonisolated private static func bounded(_ image: CGImage) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > 96 else { return image }
        let width = max(1, image.width * 96 / longest)
        let height = max(1, image.height * 96 / longest)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    func cancel() {
        generation &+= 1
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        image = nil
    }
}
