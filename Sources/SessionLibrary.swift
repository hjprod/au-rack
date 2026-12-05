import AppKit

/// The session library: one folder of .aurack files, browsed like a synth's patch list.
/// Sessions are loaded, saved, renamed, duplicated and deleted from AU Rack's own menu,
/// without going through the macOS open / save panels.
enum SessionLibrary {
    private static let key = "sessionFolder"

    /// Library folder: chosen once; by default ~/Documents/Templates AURack (created if needed).
    static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: key) {
            let u = URL(fileURLWithPath: p, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let u = docs.appendingPathComponent("Templates AURack", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func setFolder(_ url: URL) { UserDefaults.standard.set(url.path, forKey: key) }

    /// Sessions of the library, sorted by name as the Finder does.
    static var sessions: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "aurack" }
            .sorted { $0.deletingPathExtension().lastPathComponent
                .localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending }
    }

    static func url(named name: String) -> URL {
        folder.appendingPathComponent(name).appendingPathExtension("aurack")
    }

    /// A file name without characters the Finder refuses.
    static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func displayName(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
}

/// Small name prompt (sheet): text field pre-filled and selected.
enum NamePrompt {
    static func ask(in window: NSWindow, title: String, message: String = "", name: String, ok: String,
                    completion: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: L("Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { resp in
            guard resp == .alertFirstButtonReturn else { return }
            let n = SessionLibrary.clean(field.stringValue)
            if !n.isEmpty { completion(n) }
        }
        DispatchQueue.main.async { field.selectText(nil) }
    }

    static func confirm(in window: NSWindow, title: String, message: String, ok: String, destructive: Bool = false,
                        completion: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let b = alert.addButton(withTitle: ok)
        b.hasDestructiveAction = destructive
        alert.addButton(withTitle: L("Cancel"))
        alert.beginSheetModal(for: window) { resp in if resp == .alertFirstButtonReturn { completion() } }
    }
}

/// Rebuilds the "Sessions" menu each time it opens (menu bar).
final class SessionMenuDelegate: NSObject, NSMenuDelegate {
    let build: (NSMenu) -> Void
    init(build: @escaping (NSMenu) -> Void) { self.build = build }
    func menuNeedsUpdate(_ menu: NSMenu) { build(menu) }
}
