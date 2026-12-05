import AppKit
import AVFoundation
import AudioToolbox
import CoreAudioKit

/// Container that shows the plugin view at its native size, scaled
/// (bounds = native size, frame = window size → AppKit scales drawing and mouse).
final class ScalingContainer: NSView {
    private(set) var nativeSize: NSSize
    let content: NSView

    init(content: NSView, nativeSize: NSSize) {
        self.content = content
        self.nativeSize = nativeSize
        super.init(frame: NSRect(origin: .zero, size: nativeSize))
        content.autoresizingMask = []
        content.setFrameOrigin(.zero)
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        setBoundsSize(nativeSize)
    }

    func setNativeSize(_ s: NSSize) {
        nativeSize = s
        setBoundsSize(s)
    }

    var scale: CGFloat { nativeSize.width > 0 ? frame.width / nativeSize.width : 1 }
}

/// Plugin editor window: AUv3 UI -> AUv2 Cocoa UI -> Apple generic view.
/// Resizable with locked aspect ratio (50 % → 300 %).
final class PluginWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private var frameObserver: NSObjectProtocol?
    private var viewController: NSViewController?
    private var container: ScalingContainer!
    private let baseTitle: String
    private let scaleKey: String
    private static let minScale: CGFloat = 0.5
    private static let maxScale: CGFloat = 3.0

    static func make(for slot: Slot, completion: @escaping (PluginWindowController) -> Void) {
        slot.unit.auAudioUnit.requestViewController { vc in
            DispatchQueue.main.async {
                completion(PluginWindowController(slot: slot, vc: vc))
            }
        }
    }

    private init(slot: Slot, vc: NSViewController?) {
        baseTitle = "\(slot.name) — \(slot.manufacturer)"
        let d = slot.component
        scaleKey = "scale.\(d.componentType).\(d.componentSubType).\(d.componentManufacturer)"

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
        container = ScalingContainer(content: content, nativeSize: size)

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenNone]   // green button = fit to screen, no full screen
        super.init(window: w)
        w.delegate = self
        container.autoresizingMask = [.width, .height]
        w.contentView = container

        let saved = UserDefaults.standard.double(forKey: scaleKey)
        applyNativeSize(size, scale: saved > 0 ? CGFloat(saved) : 1)

        // The plugin resizes itself (internal zoom, expanding panel…)
        content.postsFrameChangedNotifications = true
        frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
                                                               object: content, queue: .main) { [weak self] _ in
            self?.pluginResizedItself()
        }
        w.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Scale

    /// Visible area of the window's screen (menu bar and Dock excluded).
    private var screenArea: NSRect {
        (window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// Largest scale at which the plugin still fits on screen (capped at 300 %).
    private func maxScaleOnScreen(for s: NSSize) -> CGFloat {
        guard let w = window else { return Self.maxScale }
        let vis = screenArea
        let titleBar = w.frame.height - w.contentLayoutRect.height
        let fit = min(vis.width / s.width, (vis.height - titleBar) / s.height)
        return max(min(Self.maxScale, fit), min(Self.minScale, fit))
    }

    private func applyNativeSize(_ s: NSSize, scale: CGFloat) {
        guard let w = window else { return }
        let maxSc = maxScaleOnScreen(for: s)
        let minSc = min(Self.minScale, maxSc)
        let sc = min(max(scale, minSc), maxSc)
        container.setNativeSize(s)
        w.contentAspectRatio = s
        w.contentMinSize = NSSize(width: s.width * minSc, height: s.height * minSc)
        w.contentMaxSize = NSSize(width: s.width * maxSc, height: s.height * maxSc)
        let top = w.frame.maxY
        w.setContentSize(NSSize(width: (s.width * sc).rounded(), height: (s.height * sc).rounded()))
        var f = w.frame
        f.origin.y = top - f.height
        w.setFrame(clampToScreen(f), display: true)
        updateTitle()
    }

    private func clampToScreen(_ r: NSRect) -> NSRect {
        let vis = screenArea
        var f = r
        f.origin.x = min(max(f.minX, vis.minX), max(vis.minX, vis.maxX - f.width))
        f.origin.y = min(max(f.minY, vis.minY), max(vis.minY, vis.maxY - f.height))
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

    /// Green button: largest size that fits the screen, aspect ratio kept (max 300 %).
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        let s = container.nativeSize
        let sc = maxScaleOnScreen(for: s)
        let content = NSSize(width: (s.width * sc).rounded(), height: (s.height * sc).rounded())
        var f = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        f.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - f.height)
        return clampToScreen(f)
    }

    /// Moved to another display: re-fit if it no longer fits.
    func windowDidChangeScreen(_ notification: Notification) {
        applyNativeSize(container.nativeSize, scale: container.scale)
    }

    private func pluginResizedItself() {
        let s = container.content.frame.size
        guard s.width > 10, s.height > 10, s != container.nativeSize else { return }
        let sc = container.scale
        applyNativeSize(s, scale: sc)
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

    private func setScale(_ s: CGFloat) {
        applyNativeSize(container.nativeSize, scale: s)
        saveScale()
    }

    private func saveScale() {
        UserDefaults.standard.set(Double(container.scale), forKey: scaleKey)
    }

    private func updateTitle() {
        window?.title = "\(baseTitle)  ·  \(Int((container.scale * 100).rounded())) %"
    }

    @objc func pluginActualSize(_ sender: Any?) { setScale(1) }
    @objc func pluginZoomIn(_ sender: Any?) { setScale(container.scale * 1.25) }
    @objc func pluginZoomOut(_ sender: Any?) { setScale(container.scale / 1.25) }

    func windowDidResize(_ notification: Notification) {
        updateTitle()
        if let w = window, w.isVisible, !w.inLiveResize { saveScale() }   // green button / menu zoom
    }
    func windowDidEndLiveResize(_ notification: Notification) { saveScale() }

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

    func windowWillClose(_ notification: Notification) {
        if let o = frameObserver { NotificationCenter.default.removeObserver(o) }
        frameObserver = nil
        saveScale()
        // Take the plugin's view out now, while the plugin is still alive: left in the window it
        // would be freed later, possibly after the plugin itself (crash inside the plugin's code).
        for v in container.subviews { v.removeFromSuperview() }
        window?.contentView = nil
        viewController = nil
        onClose?()
    }
}
