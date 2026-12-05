import AppKit

/// Recently opened / saved sessions (like Logic's projects): Dock icon right-click menu,
/// File ▸ Open Recent and the menu-bar menu. Up to 10, most recent first; missing files are skipped.
enum RecentSessions {
    private static let key = "recentSessions"
    private static let limit = 10

    static var urls: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func note(_ url: URL) {
        // the Dock shows file names as the Finder does: hide ".aurack" (as Logic hides ".logicx")
        var rv = URLResourceValues()
        rv.hasHiddenExtension = true
        var u = url
        try? u.setResourceValues(rv)
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        list.removeAll { $0 == url.path }
        list.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key)
        // macOS's own recent-documents list: this is what the Dock shows on right-click,
        // also when AU Rack is not running (as with Logic)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    /// Fills `menu` with one item per session (name without extension, session icon).
    static func fill(_ menu: NSMenu, open: @escaping (URL) -> Void, withClear: Bool, newestLast: Bool = false) {
        menu.removeAllItems()
        let list = newestLast ? Array(urls.reversed()) : urls
        if list.isEmpty {
            let none = NSMenuItem(title: L("No recent sessions"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for url in list {
            let item = BlockMenuItem(url.deletingPathExtension().lastPathComponent) { open(url) }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            item.toolTip = url.path
            menu.addItem(item)
        }
        if withClear && !list.isEmpty {
            menu.addItem(.separator())
            menu.addItem(BlockMenuItem(L("Clear Menu")) { clear() })
        }
    }
}

/// Rebuilds an "Open Recent" submenu each time it opens.
final class RecentMenuDelegate: NSObject, NSMenuDelegate {
    let open: (URL) -> Void
    init(open: @escaping (URL) -> Void) { self.open = open }
    func menuNeedsUpdate(_ menu: NSMenu) { RecentSessions.fill(menu, open: open, withClear: true) }
}
