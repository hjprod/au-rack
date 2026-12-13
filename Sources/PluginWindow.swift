import AppKit
import AVFoundation
import AudioToolbox
import CoreAudioKit

/// Holds the plugin's view at the plugin's own size. AU Rack never zooms a plugin: stretched from
/// outside, many plugins (Arturia, Surge, some Waves…) misplace clicks or stop refreshing. Like in
/// Logic, a plugin that offers several sizes does it itself (its corner grip, its ⚙ menu) and the
/// window follows.
final class PluginContainer: NSView {
    let content: NSView

    init(content: NSView) {
        self.content = content
        super.init(frame: NSRect(origin: .zero, size: content.frame.size))
        content.autoresizingMask = []
        content.setFrameOrigin(.zero)
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Plugin editor window: AUv3 UI -> AUv2 Cocoa UI -> Apple generic view, at the plugin's size.
final class PluginWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private var frameObserver: NSObjectProtocol?
    private var viewController: NSViewController?
    private var container: PluginContainer!

    static func make(for slot: Slot, completion: @escaping (PluginWindowController) -> Void) {
        slot.unit.auAudioUnit.requestViewController { vc in
            DispatchQueue.main.async {
                completion(PluginWindowController(slot: slot, vc: vc))
            }
        }
    }

    private init(slot: Slot, vc: NSViewController?) {
        let content: NSView
        var size: NSSize
        if let vc {
            viewController = vc
            content = vc.view
            size = vc.preferredContentSize
            if size.width < 10 || size.height < 10 { size = vc.view.frame.size }
        } else {
            content = PluginWindowController.cocoaView(for: slot.unit)
                ?? PluginWindowController.genericView(for: slot.unit)
            size = content.frame.size
        }
        if size.width < 10 || size.height < 10 { size = NSSize(width: 600, height: 400) }
        content.setFrameSize(size)
        container = PluginContainer(content: content)

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenNone]
        w.title = "\(slot.name) — \(slot.manufacturer)"
        super.init(window: w)
        w.delegate = self
        w.contentView = container

        // The plugin resizes itself (its own zoom, a panel opening…): the window follows.
        content.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
                                                               object: content, queue: .main) { [weak self] _ in
            self?.pluginResizedItself()
        }
        w.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Visible area of the window's screen (menu bar and Dock excluded).
    private var screenArea: NSRect {
        (window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func clampToScreen(_ r: NSRect) -> NSRect {
        let vis = screenArea
        var f = r
        f.origin.x = min(max(f.minX, vis.minX), max(vis.minX, vis.maxX - f.width))
        f.origin.y = min(max(f.minY, vis.minY), max(vis.minY, vis.maxY - f.height))
        if f.height > vis.height { f.origin.y = vis.maxY - f.height }   // taller than the screen: title bar kept on it
        return f
    }

    /// Centred in the visible area of the main screen (or of the screen it is already on).
    func centreOnScreen() {
        guard let w = window else { return }
        let vis = (w.isVisible ? w.screen : nil)?.visibleFrame ?? NSScreen.main?.visibleFrame ?? screenArea
        var f = w.frame
        f.origin = NSPoint(x: (vis.midX - f.width / 2).rounded(), y: (vis.midY - f.height / 2).rounded())
        w.setFrame(clampToScreen(f), display: w.isVisible)
    }

    private func pluginResizedItself() {
        guard let w = window else { return }
        let s = container.content.frame.size
        guard s.width > 10, s.height > 10, s != container.frame.size else { return }
        // centred vertically on the screen (a drawer opening downwards — Arturia's effects — never
        // runs off the bottom); left where it is across
        w.setContentSize(s)
        var f = w.frame
        f.origin.y = (screenArea.midY - f.height / 2).rounded()
        w.setFrame(clampToScreen(f), display: true)
        // Many plugins only set their real size once on screen: keep them centred meanwhile.
        if Date() < recentreUntil { centreOnScreen() }
    }

    /// Window shown: centre now, and again once late-sizing plugins have settled.
    private var recentreUntil = Date.distantPast
    override func showWindow(_ sender: Any?) {
        recentreUntil = Date().addingTimeInterval(1.5)
        centreOnScreen()
        super.showWindow(sender)
        for delay in [0.15, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, Date() < self.recentreUntil else { return }
                self.centreOnScreen()
            }
        }
    }

    // MARK: Views

    /// Cocoa UI of an AUv2 (kAudioUnitProperty_CocoaUI).
    static func cocoaView(for unit: AVAudioUnit) -> NSView? {
        let au = unit.audioUnit
        var size: UInt32 = 0
        var writable: DarwinBoolean = false
        guard AudioUnitGetPropertyInfo(au, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0,
                                       &size, &writable) == noErr,
              size >= UInt32(2 * MemoryLayout<UnsafeRawPointer>.size) else { return nil }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
        defer { buf.deallocate() }
        guard AudioUnitGetProperty(au, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, buf, &size) == noErr
        else { return nil }
        // struct AudioUnitCocoaViewInfo { CFURLRef bundle; CFStringRef viewClass[1]; }
        let ptrs = buf.assumingMemoryBound(to: UnsafeRawPointer?.self)
        guard let urlPtr = ptrs[0], let classPtr = ptrs[1] else { return nil }
        let url = Unmanaged<CFURL>.fromOpaque(urlPtr).takeRetainedValue() as URL
        let className = Unmanaged<CFString>.fromOpaque(classPtr).takeRetainedValue() as String
        guard let bundle = Bundle(url: url), bundle.load(),
              let cls = bundle.classNamed(className) as? NSObject.Type else { return nil }
        // AUCocoaUIBase protocol is not exposed to Swift by the Command Line Tools → direct ObjC runtime call
        let factory = cls.init()
        let sel = NSSelectorFromString("uiViewForAudioUnit:withSize:")
        guard factory.responds(to: sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, AudioUnit, NSSize) -> Unmanaged<NSView>?
        let fn = unsafeBitCast(factory.method(for: sel), to: Fn.self)
        return fn(factory, sel, au, NSSize(width: 600, height: 400))?.takeUnretainedValue()
    }

    static func genericView(for unit: AVAudioUnit) -> NSView {
        let v = AUGenericView(audioUnit: unit.audioUnit)
        v.showsExpertParameters = true
        return v
    }

    /// Closing a plugin's window only hides it, as in Logic: its interface is created once, then
    /// kept for as long as the plugin is in the rack. Built and torn down at every opening, some
    /// interfaces (Soundtoys…) end up no longer following their own controls.
    private var destroying = false
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if destroying { return true }
        sender.orderOut(nil)
        return false
    }

    /// The plugin leaves the rack (removed, replaced, another session): its interface goes for good.
    func destroy() {
        destroying = true
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let o = frameObserver { NotificationCenter.default.removeObserver(o) }
        frameObserver = nil
        // Take the plugin's view out now, while the plugin is still alive: left in the window it
        // would be freed later, possibly after the plugin itself (crash inside the plugin's code).
        for v in container.subviews { v.removeFromSuperview() }
        window?.contentView = nil
        viewController = nil
        onClose?()
    }
}
