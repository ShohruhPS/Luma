import SwiftUI

extension Diagnostics {
    static func testFeatures(_ control: NotchPanelController, inside: CGPoint, outside: CGPoint) async {
        let model = control.model
        let shelf = model.shelf
        let panel = control.panel
        let frame = panel.frame
        let g = model.geometry
        control.workspaceChanged(space: false)
        precondition(!model.tucked && model.state == .live && panel.collectionBehavior.contains(.stationary))
        precondition(panel.contentView?.registeredDraggedTypes.contains(.fileURL) == true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let repo = FileManager.default.fileExists(atPath: cwd.appendingPathComponent("Preview.png").path)
            ? cwd : cwd.appendingPathComponent("outputs/Luma")
        let files = ["Preview.png", "README.md", "Transition.png"].map { repo.appendingPathComponent($0) }
        precondition(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
                     "Run the file tests from the Luma checkout")
        precondition(board.writeObjects(files as [NSURL]))
        let input = ShelfManager.files(on: board)
        print("File URLs on test pasteboard", input.count, "AirDrop available",
              NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: input) == true)
        precondition(input == files)
        let host = panel.contentView as! IslandHost
        let info = FileDragFixture(panel, board)
        let midpoint = NotchGeometry.canvas.width / 2
        precondition(control.updateDrop(at: .init(x: 2, y: 240)) == [])
        let before = model.feedbackLog.count
        info.draggingLocation = host.convert(.init(x: midpoint, y: 6), to: nil)
        precondition(host.draggingEntered(info) == [])
        precondition(model.dropping && model.zone == nil)
        await wait(0.52)
        checkSize(control, g.open)
        let left = CGPoint(x: midpoint - 72, y: 95)
        let right = CGPoint(x: midpoint + 72, y: 95)
        info.draggingLocation = host.convert(right, to: nil)
        precondition(host.draggingUpdated(info) == .copy)
        precondition(host.draggingUpdated(info) == .copy)
        precondition(model.zone == .airDrop)
        await wait(0.34)
        report(control, "airdrop")
        info.draggingLocation = host.convert(left, to: nil)
        precondition(host.draggingUpdated(info) == .copy)
        if model.preferences.haptics { precondition(model.feedbackLog.count == before + 3) }
        await wait(0.35)
        report(control, "drop")
        control.testPointer = CGPoint(x: frame.midX - 72, y: frame.maxY - 95)
        precondition(host.prepareForDragOperation(info))
        precondition(host.performDragOperation(info))
        host.draggingEnded(info)
        precondition(!control.receivingFiles && model.page == .files && model.hasPages)
        shelf.add(files)
        precondition(shelf.urls == files)
        await wait(0.9)
        report(control, "shelf")
        let tile = host.hitTest(host.convert(CGPoint(x: midpoint, y: 96), to: host.superview))
        print("File drag source", String(describing: tile))
        precondition(tile is FileDragView)
        let item = FileDragView.item(files[0], at: .zero, image: nil)
        board.clearContents()
        precondition(board.writeObjects([item.item as! NSPasteboardWriting]))
        precondition(ShelfManager.files(on: board) == [files[0]])
        let preview = ShelfPreview()
        preview.load(files[0])
        await wait(0.6)
        if let image = preview.image, let rep = image.representations.first {
            print("Thumbnail pixels", rep.pixelsWide, rep.pixelsHigh)
            precondition(rep.pixelsWide <= 96 && rep.pixelsHigh <= 96)
        } else { print("No thumbnail returned") }
        preview.cancel()
        precondition(preview.image == nil)
        model.navigate(1)
        await wait(0.45)
        precondition(model.page == .music && model.hasPages)
        report(control, "music-pages")
        model.navigate(-1)
        await wait(0.4)
        precondition(model.page == .files)
        model.removeFile(files[0])
        precondition(shelf.urls.count == 2)
        model.clearFiles()
        precondition(!model.hasPages && model.page == .music && shelf.urls.isEmpty)
        control.testPointer = outside
        control.route()
        await wait(0.9)
        precondition(model.state == .live)
        print("Shelf, AirDrop zone, haptics, URL drag-out, page gestures and clear passed")
        let monitor = BatteryMonitor()
        var callbacks = 0
        var alerts: [BatteryReading.Alert] = []
        monitor.start { reading, alert in
            callbacks += 1
            if let alert { alerts.append(alert) }
        }
        monitor.accept(.init(pluggedIn: false, percent: 36))
        alerts.removeAll()
        callbacks = 0
        monitor.accept(.init(pluggedIn: false, percent: 36))
        precondition(callbacks == 0)
        for reading in [BatteryReading(pluggedIn: true, percent: 36), .init(pluggedIn: true, percent: 38),
                        .init(pluggedIn: false, percent: 38), .init(pluggedIn: false, percent: 15),
                        .init(pluggedIn: false, percent: 14), .init(pluggedIn: false, percent: 9)] {
            monitor.accept(reading)
        }
        precondition(alerts == [.connected, .unplugged, .low, .critical])
        monitor.stop()
        precondition(!monitor.running && monitor.last == nil)
        model.power(.init(pluggedIn: true, percent: 76), alert: .connected)
        if model.preferences.haptics { precondition(model.feedbackLog.last == .generic) }
        await wait(0.55)
        checkSize(control, CGSize(width: g.batteryWidth, height: g.cutout.height))
        report(control, "charging")
        model.power(.init(pluggedIn: true, percent: 100), alert: nil)
        await wait(0.31)
        report(control, "full-charge")
        precondition(model.battery.percent == 100 && model.state == .battery)
        await wait(1.95)
        precondition(model.state == .live)
        model.power(.init(pluggedIn: false, percent: 9), alert: .critical)
        await wait(0.48)
        report(control, "critical")
        control.testPointer = inside
        control.route()
        await wait(0.25)
        precondition(model.inside && model.state == .live)
        control.testPointer = outside
        control.route()
        await wait(0.36)
        model.power(.init(pluggedIn: false, percent: 15), alert: .low)
        model.show(.init(kind: .volume, level: 0.4))
        precondition(model.state == .hud)
        await wait(1.72)
        precondition(model.state == .live && panel.frame == frame)
        print("Power baseline, duplicate suppression, thresholds, live update, timeout, hover and HUD priority passed")
    }
}

private final class FileDragFixture: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?
    let draggingPasteboard: NSPasteboard
    init(_ window: NSWindow, _ board: NSPasteboard) {
        draggingDestinationWindow = window
        draggingPasteboard = board
    }
    var draggingSource: Any? { nil }
    var draggingLocation = NSPoint.zero
    let draggingSourceOperationMask = NSDragOperation.copy
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 3
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
