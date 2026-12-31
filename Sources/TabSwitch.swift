import AppKit

enum TabSwitch {
    // AppKit can fetch app metadata over IPC. Reuse it until the frontmost
    // running application changes, but always read fresh window positions.
    @MainActor private static var lastFront: (app: NSRunningApplication, bundle: String)?
    @MainActor private static func identifier(_ app: NSRunningApplication) -> String {
        if let lastFront, lastFront.app.isEqual(app) { return lastFront.bundle }
        guard let bundle = app.bundleIdentifier else { return "" }
        lastFront = (app, bundle)
        return bundle
    }

    // No tab contents, window titles or screenshots are needed. Only inspect
    // the front application's window geometry on a click while music is visible.
    @MainActor static func inTabStrip(_ location: CGPoint) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let bundle = identifier(app)
        guard supportsTabs(bundle),
              let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [NSDictionary] else { return false }
        let point = CGPoint(x: location.x, y: primary.frame.maxY - location.y)
        for window in windows {
            guard (window[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.contains(point) else { continue }

            let screen = NSScreen.screens.first { $0.frame.contains(location) }
            let inset = screen.map { abs(frame.minY - (primary.frame.maxY - $0.frame.maxY)) < 1
                ? $0.safeAreaInsets.top : 0 } ?? 0
            return inStrip(point, frame: frame, topInset: inset, bundle: bundle)
        }
        return false
    }

    // Only infer tab clicks in apps with a known tab strip. A Telegram
    // mini-app toolbar or Settings button must never count as a tab.
    static func supportsTabs(_ bundle: String) -> Bool {
        switch bundle {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.apple.finder",
             "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.google.Chrome",
             "com.google.Chrome.canary", "org.chromium.Chromium", "org.mozilla.firefox",
             "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera":
            return true
        default: return false
        }
    }

    static func inStrip(_ point: CGPoint, frame: CGRect, topInset: CGFloat, bundle: String) -> Bool {
        guard supportsTabs(bundle), frame.width >= 240, frame.height >= 120, frame.contains(point) else { return false }
        let y = point.y - frame.minY - topInset
        let x = point.x - frame.minX
        if y < 0 || (x < 68 && y < 32) { return false }
        switch bundle {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.apple.finder":
            return (38...82).contains(y)
        case "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92":
            return (28...78).contains(y)
        default:
            return y < 44
        }
    }

    static func shortcut(_ code: UInt16, _ flags: NSEvent.ModifierFlags, bundle: String = "") -> Bool {
        let mods = flags.intersection([.command, .option, .control, .shift])
        switch code {
        case 48: return mods == .control || mods == [.control, .shift]  // Control-Tab
        case 30, 33: return mods == [.command, .shift]                 // Brackets
        case 123, 124: return mods == [.command, .option]              // Arrows
        case 116, 121: return mods == .control                        // Page up/down
        case 18, 19, 20, 21, 22, 23, 25, 26, 28:
            // In Finder, Command-1..4 change view mode rather than switching tabs.
            return mods == .command && bundle != "com.apple.finder"
        default: return false
        }
    }
}
