import AppKit
import AVFoundation
import AudioToolbox
import CoreAudio
import UniformTypeIdentifiers

/// Main window styled as hardware rack: header (logo, display, meters, master, MIDI LED),
/// scrollable rack (2U instrument + 1U effects + add slot), footer (sessions + status display).
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let rack = AudioRack.shared
    private var instruments: [AVAudioUnitComponent] = []
    private var effectComponents: [AVAudioUnitComponent] = []
    private var devices: [OutputDevice] = []
    private var pluginWindows: [ObjectIdentifier: PluginWindowController] = [:]
    private var pickerPopover: NSPopover?

    private let header = RackHeaderView()
    private let stack = RackStackView()
    private let scroll = NSScrollView()
    private let footer = RackFooterView()
    /// CAPTURE: files being written (a second click meanwhile is ignored).
    private var capturing = false
    /// CAPTURE waiting for a reverb tail to fade.
    private var tailTimer: Timer?
    private var tailFrom: Int?
    private var meterTimer: Timer?
    private var volumeBeforeMute: Float?
    /// Called when the rack window is closed (the app moves to the menu bar).
    var onClose: (() -> Void)?
    private let zoom = ZoomView()
    private var rackContentHeight: CGFloat = 0

    // Computer keyboard
    private var keyMonitor: Any?
    private var heldNotes: [UInt16: UInt8] = [:]
    private var octave = 4
    private static let whiteKeys: [UInt16: Int] = [0: 0, 1: 2, 2: 4, 3: 5, 5: 7, 4: 9, 38: 11, 40: 12, 37: 14, 41: 16]
    private static let blackKeys: [UInt16: Int] = [13: 1, 14: 3, 17: 6, 16: 8, 32: 10, 31: 13, 35: 15]

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: MainWindowController.defaultWidth, height: 740),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "AU Rack"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Rack.background
        // Resizing scales the whole rack (19" proportions kept); the height follows the modules.
        w.minSize = NSSize(width: 600, height: 300)
        w.collectionBehavior = [.fullScreenNone]
        w.isReleasedWhenClosed = false          // the window is shown again from the menu bar
        super.init(window: w)
        w.delegate = self
        buildUI()
        reloadComponents()
        devices = AudioRack.outputDevices()
        rack.onChange = { [weak self] in self?.refresh() }
        restoreArpDefaults()
        installKeyboard()
        startMeters()
        refresh()
        // always opens at its default size, centred on screen (nothing remembered: simple, predictable)
        var f = w.frame
        f.size.width = Self.defaultWidth
        w.setFrame(f, display: false)
        fitToScreen()
        // final size computed before the window appears: it opens directly at its size
        zoom.layoutSubtreeIfNeeded()
        stack.relayout()
        fitHeight(rackContent: stack.lastContentHeight)
        w.center()
    }

    /// Keeps the rack inside the visible area of its screen (small laptop screens, unplugged display…).
    /// Size the window opens at: the rack drawn 12 % larger than its design size (easier to read).
    static let defaultWidth: CGFloat = (ZoomView.designWidth * 1.12).rounded()

    /// Window height that shows the whole rack at a given window width (scaled rack), within the screen.
    private func rackHeight(forWidth width: CGFloat) -> CGFloat {
        let s = width / ZoomView.designWidth
        let wanted = ZoomView.titleBar + s * (RackHeaderView.height + rackContentHeight + RackFooterView.height)
        let vis = (window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 2000
        return min(max(wanted, window?.minSize.height ?? 300), vis)
    }

    /// The rack's content changed (effect added, ARP / DRUMS shown…): the window follows it and is
    /// centred on screen again.
    /// The macOS placement (launch, session opened, size changed): centred across, a little above
    /// the middle — where a new window opens.
    private func centreOnScreen() { window?.center() }

    private func fitHeight(rackContent: CGFloat) {
        guard rackContent > 0 else { return }
        rackContentHeight = rackContent
        guard let w = window else { return }
        var f = w.frame
        let h = rackHeight(forWidth: f.width)
        guard abs(f.height - h) > 0.5 else { return }
        f.size.height = h
        w.setFrame(f, display: w.isVisible, animate: false)
        w.center()                                                 // the macOS placement, as at launch
    }

    /// Which edge drives the scale during one live resize, chosen once at the start: switching
    /// between width and height from one mouse event to the next made the window jump.
    private enum ResizeAxis { case undecided, width, height }
    private var resizeAxis = ResizeAxis.undecided
    func windowWillStartLiveResize(_ notification: Notification) { resizeAxis = .undecided }
    func windowDidEndLiveResize(_ notification: Notification) { resizeAxis = .undecided }

    /// Dragging the window edge: the width sets the scale, the height follows (proportions kept).
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard rackContentHeight > 0 else { return frameSize }
        let vis = (sender.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var width = frameSize.width
        if resizeAxis == .undecided {
            let dw = abs(frameSize.width - sender.frame.width), dh = abs(frameSize.height - sender.frame.height)
            if dw > 0.5 { resizeAxis = .width } else if dh > 0.5 { resizeAxis = .height }
        }
        // top / bottom edge: scale from the height
        if resizeAxis == .height {
            let unit = RackHeaderView.height + rackContentHeight + RackFooterView.height
            width = (frameSize.height - ZoomView.titleBar) / unit * ZoomView.designWidth
        }
        width = min(max(width, sender.minSize.width), vis.width > 0 ? vis.width : width)
        return NSSize(width: width, height: rackHeight(forWidth: width))
    }

    /// Green button: largest rack that fits the screen.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        let unit = RackHeaderView.height + rackContentHeight + RackFooterView.height
        let s = min(newFrame.width / ZoomView.designWidth, (newFrame.height - ZoomView.titleBar) / unit)
        let w = ZoomView.designWidth * s
        let h = ZoomView.titleBar + unit * s
        return NSRect(x: window.frame.minX, y: newFrame.maxY - h, width: w, height: h)
    }

    /// Keeps the rack inside the visible area of its screen (small laptop screens, unplugged display…).
    private func fitToScreen() {
        guard let w = window, let vis = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
        var f = w.frame
        f.size.width = min(f.width, vis.width)
        f.size.height = min(f.height, vis.height)
        f.origin.x = min(max(f.minX, vis.minX), vis.maxX - f.width)
        f.origin.y = min(max(f.minY, vis.minY), vis.maxY - f.height)
        if f != w.frame { w.setFrame(f, display: true) }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Construction

    private func buildUI() {
        guard let content = window?.contentView else { return }

        scroll.documentView = stack
        stack.onContentHeight = { [weak self] h in self?.fitHeight(rackContent: h) }
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = Rack.background
        scroll.scrollerStyle = .overlay
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView,
                                               queue: .main) { [weak self] _ in self?.stack.relayout() }

        // Everything is drawn at the rack's design width and scaled as a whole with the window
        // (a 19" rack keeps its proportions at any size).
        zoom.frame = content.bounds
        zoom.autoresizingMask = [.width, .height]
        content.addSubview(zoom)
        zoom.header = header
        zoom.scroll = scroll
        zoom.footer = footer
        for v in [header, scroll, footer] as [NSView] { zoom.addSubview(v) }

        // Header
        header.lcd.onClick = { [weak self] v in self?.showAudioMenu(from: v) }
        header.knob.value = CGFloat(rack.pendingVolume ?? rack.engine.mainMixerNode.outputVolume)
        header.knob.onChange = { [weak self] v in
            self?.setVolumeUndoable(Float(v))
            self?.setStatus(LF("Master: %.0f %%", v * 100))
        }

        // Instrument
        stack.instrument.onChange = { [weak self] in self?.showInstrumentMenu(nil) }
        stack.instrument.onEdit = { [weak self] in
            guard let self, let s = self.rack.instrument else { return }
            self.openEditor(for: s)
        }
        stack.instrument.onRemove = { [weak self] in self?.removeInstrument() }

        // Arpeggiator
        stack.instrument.onArp = { [weak self] in self?.toggleArp() }
        stack.arp.onChange = { [weak self] s in self?.applyArp(s) }
        stack.instrument.onDrums = { [weak self] in self?.toggleDrums() }
        stack.drums.onChange = { [weak self] s in self?.applyDrums(s) }
        // master tempo in the bottom bar: same tempo as the ARP / DRUMS screens, always visible
        let masterDrag = TempoDragger()
        footer.tempoR.onDrag = { [weak self] dy, fine in
            guard let self, let v = masterDrag.next(self.rack.arp.settings.bpm, dy, fine: fine) else { return }
            self.stack.drums.onBPM?(v)
        }
        footer.tempoR.onReset = { [weak self] in self?.stack.drums.onBPM?(120) }
        footer.tempoR.menuProvider = { [weak self] in
            ArpMenus.tempo(self?.rack.arp.settings ?? .init(), external: false) { n in self?.stack.drums.onBPM?(n.bpm) }
        }
        footer.tempoR.toolTip = L("Master tempo (ARP, DRUMS and the plugins' own sync) · drag or scroll: 1 BPM (⇧ = 0.1) · click for presets · double-click = 120")
        stack.drums.onBPM = { [weak self] b in
            guard let self else { return }
            var a = self.rack.arp.settings
            a.bpm = min(max(b, 30), 300)
            self.applyArp(a, quiet: true)
            self.setStatus(LF("Tempo: %.1f BPM", a.bpm))
        }

        // Effects
        stack.addPlate.onAdd = { [weak self] in self?.showEffectMenu(nil) }
        stack.addPlate.gainK.onChange = { [weak self] v in self?.setMakeupUndoable(Float(v) * 36 - 12) }
        stack.addPlate.gainK.onOptionClick = { [weak self] in self?.applyMakeupAdvice() }
        loudnessTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateLoudness() }
        stack.onMove = { [weak self] from, to in
            self?.moveEffectUndoable(from: from, to: to)
            self?.setStatus(LF("Effect moved to slot %ld.", to + 1))
        }

        // Footer
        footer.newB.onClick = { [weak self] in self?.newSession(nil) }
        footer.openB.onClick = { [weak self] in self?.openSession(nil) }
        footer.saveB.onClick = { [weak self] in self?.saveSession(nil) }
        footer.statusMenu = { [weak self] in self?.captureMenu() ?? NSMenu() }
        updateKeyboardHint()
    }

    // MARK: - Data

    private func reloadComponents() {
        instruments = AudioRack.components([kAudioUnitType_MusicDevice])
        effectComponents = AudioRack.components([kAudioUnitType_Effect, kAudioUnitType_MusicEffect])
        setStatus(LF("%ld instruments · %ld AU effects found", instruments.count, effectComponents.count))
    }

    private func refresh() {
        syncArpUI()
        syncMakeupUI()
        // Instrument
        if let inst = rack.instrument {
            stack.instrument.maker = inst.manufacturer
            stack.instrument.name = inst.name
            stack.instrument.screwSalt = inst.screwSalt
        } else {
            stack.instrument.maker = ""
            stack.instrument.name = nil
        }

        // Effects: rebuild the modules
        var views: [EffectUnitView] = []
        for (i, slot) in rack.effects.enumerated() {
            let v = EffectUnitView()
            let acc = Rack.accent(for: slot.categoryIDs)
            v.index = i
            v.name = slot.name
            v.screwSalt = slot.screwSalt
            v.maker = slot.manufacturer
            v.category = acc.label
            v.accent = Rack.customColor(slot.component).map { Rack.hex($0) } ?? acc.color
            v.colorMenu = { [weak self] in
                let m = NSMenu(); m.autoenablesItems = false
                let custom = Rack.customColor(slot.component)
                m.addItem(BlockMenuItem(LF("Automatic (%@)", acc.label.capitalized), checked: custom == nil) {
                    Rack.setCustomColor(nil, for: slot.component); self?.refresh()
                })
                m.addItem(.separator())
                for p in Rack.palette {
                    let item = BlockMenuItem(L(p.name), checked: custom == p.color) {
                        Rack.setCustomColor(p.color, for: slot.component); self?.refresh()
                    }
                    item.image = Rack.swatch(p.color)
                    m.addItem(item)
                }
                return m
            }
            v.bypassed = slot.bypassed
            v.mix = CGFloat(slot.mix)
            v.onMix = { [weak self] value in
                self?.setMixUndoable(Float(value), at: i)
                let pct = Int((value * 100).rounded())
                self?.setStatus(pct >= 100 ? LF("%@: MIX 100 %% (series)", slot.name)
                                           : LF("%@: MIX %ld %% (parallel)", slot.name, pct))
            }
            v.upB.isEnabled = i > 0
            v.downB.isEnabled = i < rack.effects.count - 1
            v.onBypass = { [weak self] off in
                self?.setBypassUndoable(off, at: i)
                self?.setStatus(LF(off ? "%@: bypassed" : "%@: active", slot.name))
            }
            v.onEdit = { [weak self] in self?.openEditor(for: slot) }
            v.onUp = { [weak self] in self?.moveEffectUndoable(from: i, to: i - 1) }
            v.onDown = { [weak self] in self?.moveEffectUndoable(from: i, to: i + 1) }
            v.onRemove = { [weak self] in
                guard let self else { return }
                self.removeEffectUndoable(at: i)
                self.setStatus(LF("%@ removed.", slot.name))
            }
            views.append(v)
        }
        stack.setEffects(views)
        stack.instrument.needsDisplay = true

        // Header display
        let devName = rack.outputDeviceName
        let buf = rack.bufferSize()
        let ms = Double(buf) / rack.sampleRate * 1000
        let midi = rack.enabledMIDISourceNames
        let ch = rack.midiChannel == 0 ? "omni" : LF("channel %ld", rack.midiChannel)
        timingLine = String(format: "%.1f kHz · %u smp · %.1f ms", rack.sampleRate / 1000, buf, ms)   // compact: DSP fits on every theme
        header.lcd.lines = [
            devName,
            timingLine + loadText,
            "MIDI " + (midi.isEmpty ? L("computer keyboard") : midi.joined(separator: ", ")) + " (\(ch)) ▾"
        ]
        header.knob.value = CGFloat(rack.pendingVolume ?? rack.engine.mainMixerNode.outputVolume)
    }

    private func setStatus(_ s: String) { footer.status = s }
    func showStatus(_ s: String) { setStatus(s) }

    // MARK: - DSP load (second line of the display, refreshed twice a second)

    private var timingLine = ""
    private var loadText = ""
    private var loadTicks = 0
    private var loadShown = 0.0

    private func updateLoad() {
        loadTicks += 1
        guard loadTicks >= 15 else { return }
        loadTicks = 0
        let v = rack.loadMeter.read()
        loadShown = max(v, loadShown * 0.6)                         // fast up, gentle down
        let pct = Int((loadShown * 100).rounded())
        let text = " · DSP \(min(pct, 999))%" + (loadShown > 0.85 ? " ⚠︎" : "")
        guard text != loadText, header.lcd.lines.count > 1 else { return }
        loadText = text
        header.lcd.lines[1] = timingLine + loadText
        header.lcd.toolTip = L("DSP: share of each audio buffer spent computing it. Above ~85 %, raise the buffer size to avoid dropouts.")
    }

    private func updateKeyboardHint() {
        footer.hint = LF("Keys A→; · black W E T Y U O P · Z/X octave C%ld · Space groove", octave)   // short: fits
    }

    private func showError(_ error: Error) {
        setStatus(LF("Error: %@", error.localizedDescription))
        let a = NSAlert()
        a.messageText = L("Error")
        a.informativeText = error.localizedDescription
        a.alertStyle = .warning
        if let w = window { a.beginSheetModal(for: w) } else { a.runModal() }
    }

    // MARK: - Meters / keyboard / MIDI LED (30 fps)

    private func startMeters() {
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let (l, r) = self.rack.readPeaks()
            guard self.window?.isVisible == true else { return }   // rack hidden: skip drawing
            self.header.meter.update(l, r)
            // LIMIT light: the signal reaching the limiter went over 0 dBFS (held ~0.3 s)
            if max(l, r) > 1 { self.limitHold = 9 } else if self.limitHold > 0 { self.limitHold -= 1 }
            self.stack.addPlate.limitLED.isOn = self.limitHold > 0
            self.stack.instrument.keyboard.active = self.rack.activeNotes()
            self.updateLoad()
            if self.stack.showsDrums {
                self.stack.drums.patternD.playhead = self.rack.drums.currentStep
                let t = self.rack.arp.tempo
                self.stack.drums.bpm = t.bpm
                self.stack.drums.external = t.external
                // steady LED while the drums are on (no blinking)
                let lit = self.rack.drums.isOn
                if self.stack.instrument.drumsLED.isOn != lit { self.stack.instrument.drumsLED.isOn = lit }
            }
            if self.stack.showsArp {
                let step = self.rack.arp.currentStep
                self.stack.arp.patternD.playhead = step
                self.stack.arp.tempo = self.rack.arp.tempo
                let lit = self.rack.arp.isOn      // steady, like DRUMS
                if self.stack.instrument.arpLED.isOn != lit { self.stack.instrument.arpLED.isOn = lit }
            }
            let midiOn = self.rack.midiRecentlyActive()
            if self.header.midiLED.isOn != midiOn { self.header.midiLED.isOn = midiOn }
        }
        RunLoop.main.add(t, forMode: .common)
        meterTimer = t
    }

    // MARK: - Audio menu (click on the display)

    private func showAudioMenu(from view: NSView) {
        devices = AudioRack.outputDevices()
        let menu = NSMenu()
        let h1 = NSMenuItem(title: L("Audio output"), action: nil, keyEquivalent: "")
        h1.isEnabled = false
        menu.addItem(h1)
        for d in devices {
            let it = NSMenuItem(title: d.name, action: #selector(deviceChosen(_:)), keyEquivalent: "")
            it.target = self
            it.tag = Int(d.id)
            it.state = d.id == rack.outputDevice ? .on : .off
            it.indentationLevel = 1
            menu.addItem(it)
        }
        menu.addItem(.separator())
        let h2 = NSMenuItem(title: L("Buffer size"), action: nil, keyEquivalent: "")
        h2.isEnabled = false
        menu.addItem(h2)
        let current = rack.bufferSize()
        for f: UInt32 in [32, 64, 128, 256, 512, 1024] {
            let ms = Double(f) / rack.sampleRate * 1000
            let it = NSMenuItem(title: LF("%u samples  (%.1f ms)", f, ms),
                                action: #selector(bufferChosen(_:)), keyEquivalent: "")
            it.target = self
            it.tag = Int(f)
            it.state = f == current ? .on : .off
            it.indentationLevel = 1
            menu.addItem(it)
        }
        menu.addItem(.separator())
        let h3 = NSMenuItem(title: L("MIDI inputs"), action: nil, keyEquivalent: "")
        h3.isEnabled = false
        menu.addItem(h3)
        let sources = rack.midiSourceNames
        if sources.isEmpty {
            let none = NSMenuItem(title: L("No source detected"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            none.indentationLevel = 1
            menu.addItem(none)
        }
        for name in sources {
            let it = NSMenuItem(title: name, action: #selector(midiSourceToggled(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = name
            it.state = rack.disabledSourceNames.contains(name) ? .off : .on
            it.indentationLevel = 1
            menu.addItem(it)
        }
        let chItem = NSMenuItem(title: L("MIDI channel"), action: nil, keyEquivalent: "")
        chItem.indentationLevel = 1
        let chMenu = NSMenu()
        for c in 0...16 {
            let it = NSMenuItem(title: c == 0 ? L("Omni (all channels)") : LF("Channel %ld", c),
                                action: #selector(midiChannelChosen(_:)), keyEquivalent: "")
            it.target = self
            it.tag = c
            it.state = rack.midiChannel == c ? .on : .off
            chMenu.addItem(it)
            if c == 0 { chMenu.addItem(.separator()) }
        }
        chItem.submenu = chMenu
        menu.addItem(chItem)
        let rescan = NSMenuItem(title: L("Rescan MIDI sources"), action: #selector(rescanMIDI(_:)), keyEquivalent: "")
        rescan.target = self
        rescan.indentationLevel = 1
        menu.addItem(rescan)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    @objc private func deviceChosen(_ item: NSMenuItem) {
        rack.chooseOutputDevice(AudioDeviceID(item.tag))   // becomes the Mac's output, followed live
        setStatus(LF("Output: %@", item.title))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
    }

    @objc private func bufferChosen(_ item: NSMenuItem) {
        rack.setBufferSize(UInt32(item.tag))
        refresh()
        let real = rack.bufferSize()
        setStatus(LF("Buffer: %u samples (%.1f ms)", real, Double(real) / rack.sampleRate * 1000))
    }

    @objc private func midiSourceToggled(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        let enable = item.state != .on
        rack.setMIDISource(name, enabled: enable)
        setStatus(LF(enable ? "MIDI: %@ enabled" : "MIDI: %@ disabled", name))
    }

    @objc private func midiChannelChosen(_ item: NSMenuItem) {
        rack.midiChannel = item.tag
        setStatus(item.tag == 0 ? L("MIDI: all channels (omni)") : LF("MIDI: channel %ld only", item.tag))
    }

    @objc private func rescanMIDI(_ sender: Any?) {
        rack.connectMIDISources()
        setStatus(L("MIDI sources rescanned."))
    }

    // MARK: - Plugin picker (search)

    @objc func showInstrumentMenu(_ sender: Any?) {
        pickerPopover?.close()
        pickerPopover = PluginPicker.show(instruments, below: stack.instrument.changeB) { [weak self] c in
            self?.loadInstrument(c)
        }
    }

    @objc func showEffectMenu(_ sender: Any?) {
        pickerPopover?.close()
        _ = stack.scrollToVisible(stack.addPlate.frame)
        pickerPopover = PluginPicker.show(effectComponents, below: stack.addPlate.addB) { [weak self] c in
            self?.addEffect(c)
        }
    }

    private func loadInstrument(_ c: AVAudioUnitComponent) {
        setStatus(LF("Loading %@…", c.name))
        rack.load(c.audioComponentDescription, name: c.name) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let unit):
                let previous = self.rack.instrument.map(self.rack.saved)
                if let old = self.rack.instrument { self.closeEditor(for: old) }
                do {
                    try self.rack.setInstrument(unit)
                    self.registerInstrumentUndo(previous: previous)
                    self.setStatus(LF("%@ loaded.", c.name))
                    if let slot = self.rack.instrument { self.openEditor(for: slot) }
                } catch { self.showError(error) }
            case .failure(let e): self.showError(e)
            }
        }
    }

    private func addEffect(_ c: AVAudioUnitComponent) {
        setStatus(LF("Loading %@…", c.name))
        rack.load(c.audioComponentDescription, name: c.name) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let unit):
                do {
                    let slot = try self.rack.addEffect(unit)
                    let index = self.rack.effects.count - 1
                    self.undo.registerUndo(withTarget: self) { $0.removeEffectUndoable(at: index) }
                    self.undo.setActionName(LF("Add %@", c.name))
                    self.setStatus(LF("%@ added in slot %ld.", c.name, self.rack.effects.count))
                    _ = self.stack.scrollToVisible(self.stack.addPlate.frame)
                    self.openEditor(for: slot)
                } catch { self.showError(error) }
            case .failure(let e): self.showError(e)
            }
        }
    }

    private func removeInstrument() {
        guard let s = rack.instrument else { return }
        let previous = rack.saved(s)
        closeEditor(for: s)
        try? rack.setInstrument(nil)
        registerInstrumentUndo(previous: previous)
        // No instrument, no groove: the drums are muted with it (IN off, pattern and grid kept).
        // Same undo step as the removal (registered in the same event), so ⌘Z brings both back.
        var d = rack.drums.settings
        if d.enabled && d.muted != true { d.muted = true; applyDrums(d) }
        setStatus(L("Instrument removed."))
    }

    // MARK: - Undo / Redo (⌘Z / ⇧⌘Z)
    // Covers the rack itself: instrument and effects (add, remove, move, IN, MIX, plugin change),
    // master volume and the ARP / DRUMS settings. Plugin parameters are undone in the plugin's own editor.

    let undo = UndoManager()
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { undo }

    /// Continuous gestures (a knob being turned) become one undo step: the old value is recorded
    /// at the first change, later changes within 0.6 s belong to the same gesture.
    private var gestureTimes: [String: Date] = [:]
    private func startsGesture(_ key: String) -> Bool {
        let now = Date()
        defer { gestureTimes[key] = now }
        if undo.isUndoing || undo.isRedoing { return true }
        if let t = gestureTimes[key], now.timeIntervalSince(t) < 0.6 { return false }
        return true
    }

    func moveEffectUndoable(from: Int, to: Int) {
        guard rack.effects.indices.contains(from), rack.effects.indices.contains(to), from != to else { return }
        rack.moveEffect(from: from, to: to)
        undo.registerUndo(withTarget: self) { $0.moveEffectUndoable(from: to, to: from) }
        undo.setActionName(L("Move Effect"))
    }

    func setBypassUndoable(_ on: Bool, at i: Int) {
        guard rack.effects.indices.contains(i) else { return }
        let old = rack.effects[i].bypassed
        rack.setBypass(on, at: i)
        undo.registerUndo(withTarget: self) { $0.setBypassUndoable(old, at: i) }
        undo.setActionName(L("Effect IN"))
    }

    func setMixUndoable(_ v: Float, at i: Int) {
        guard rack.effects.indices.contains(i) else { return }
        let old = rack.effects[i].mix
        if startsGesture("mix\(i)") {
            undo.registerUndo(withTarget: self) { $0.setMixUndoable(old, at: i); $0.refresh() }
            undo.setActionName("MIX")
        }
        rack.setMix(v, at: i)
    }

    private var limitHold = 0

    func setMakeupUndoable(_ db: Float) {
        let old = rack.makeupDB
        if startsGesture("makeup") {
            undo.registerUndo(withTarget: self) { $0.setMakeupUndoable(old); $0.syncMakeupUI() }
            undo.setActionName("Make-up")
        }
        rack.makeupDB = db
        stack.addPlate.setGain(db)
        setStatus(LF("Make-up gain: %@", String(format: "%+.1f dB", db)))
    }

    // MARK: MAKE-UP advice (−18 LUFS)

    private var loudness: LoudnessMeter?
    private var loudnessRead = 0
    private var loudnessTimer: Timer?

    /// Every second: the new "Instrument + FX" audio measured, the advice dot and tooltip updated.
    private func updateLoudness() {
        let cap = rack.capture
        let sr = cap.sampleRate
        guard sr > 0 else { return }
        let pos = cap.position
        if loudness?.sampleRate != sr || pos < loudnessRead {          // new rate / timeline: start over
            loudness = LoudnessMeter(sampleRate: sr)
            loudnessRead = pos
        }
        guard let meter = loudness else { return }
        if let chunk = cap.fxSince(loudnessRead, maxFrames: Int(sr * 10)) {
            meter.feed(l: chunk.l, r: chunk.r, gainDB: rack.makeupDB)
            loudnessRead = chunk.end
        }
        let knob = stack.addPlate.gainK
        if let advice = meter.advice, let needed = meter.needed, let lufs = meter.loudness {
            knob.suggested = CGFloat((advice + 12) / 36)
            knob.suggestedBeyond = abs(needed - advice) > 0.05
            knob.toolTip = knob.suggestedBeyond
                ? LF("Instrument + effects: %.1f LUFS (last minute, before make-up)\n−18 LUFS needs %+.1f dB, beyond the knob: adjust the instrument's own volume · ⌥-click: %+.1f dB",
                     lufs, Double(needed), Double(advice))
                : LF("Instrument + effects: %.1f LUFS (last minute, before make-up)\nFor −18 LUFS: %+.1f dB · ⌥-click: apply",
                     lufs, Double(advice))
        } else {
            knob.suggested = nil
            knob.suggestedBeyond = false
            knob.toolTip = L("Make-up advice: play for a few seconds (target −18 LUFS)")
        }
    }

    private func applyMakeupAdvice() {
        guard let advice = loudness?.advice else {
            setStatus(L("Make-up advice: play for a few seconds (target −18 LUFS)")); return
        }
        setMakeupUndoable(advice)
        syncMakeupUI()
        if let needed = loudness?.needed, abs(needed - advice) > 0.05 {
            setStatus(LF("Make-up set to %+.1f dB, the knob's limit: −18 LUFS needs %+.1f dB, adjust the instrument's own volume.",
                         Double(advice), Double(needed)))
        } else {
            setStatus(LF("Make-up set to %+.1f dB (−18 LUFS).", Double(advice)))
        }
    }

    func syncMakeupUI() {
        stack.addPlate.gainK.value = CGFloat((rack.makeupDB + 12) / 36)
        stack.addPlate.setGain(rack.makeupDB)
    }

    func setVolumeUndoable(_ v: Float) {
        let mixer = rack.engine.mainMixerNode
        let old = mixer.outputVolume
        if startsGesture("volume") {
            undo.registerUndo(withTarget: self) { $0.setVolumeUndoable(old); $0.header.knob.value = CGFloat(old) }
            undo.setActionName("Master")
        }
        mixer.outputVolume = v
    }

    func removeEffectUndoable(at i: Int) {
        guard rack.effects.indices.contains(i) else { return }
        let slot = rack.effects[i]
        let su = rack.saved(slot)
        closeEditor(for: slot)
        rack.removeEffect(at: i)
        undo.registerUndo(withTarget: self) { $0.reinsertEffect(su, at: i) }
        undo.setActionName(LF("Remove %@", su.name))
    }

    /// Puts a removed effect back, with its settings, at its old place.
    private func reinsertEffect(_ su: SavedUnit, at i: Int) {
        undo.registerUndo(withTarget: self) { $0.removeEffectUndoable(at: i) }
        undo.setActionName(LF("Remove %@", su.name))
        rack.load(su.description, name: su.name) { [weak self] result in
            guard let self, case .success(let u) = result else { return }
            do {
                try self.rack.addEffect(u, bypassed: su.bypassed, mix: su.mix ?? 1, at: i)
                self.rack.applyState(su, to: u)
                self.setStatus(LF("%@ back in slot %ld.", su.name, i + 1))
            } catch { self.showError(error) }
        }
    }

    /// Instrument change / removal: back to the previous one, with its settings.
    private func registerInstrumentUndo(previous: SavedUnit?) {
        undo.registerUndo(withTarget: self) { $0.restoreInstrument(previous) }
        undo.setActionName(L("Change Instrument"))
    }

    private func restoreInstrument(_ su: SavedUnit?) {
        registerInstrumentUndo(previous: rack.instrument.map(rack.saved))
        if let old = rack.instrument { closeEditor(for: old) }
        guard let su else { try? rack.setInstrument(nil); setStatus(L("Instrument removed.")); return }
        rack.load(su.description, name: su.name) { [weak self] result in
            guard let self, case .success(let u) = result else { return }
            do {
                try self.rack.setInstrument(u)
                self.rack.applyState(su, to: u)
                self.setStatus(LF("%@ loaded.", su.name))
            } catch { self.showError(error) }
        }
    }

    // MARK: - AI categories (export / import)

    @objc func exportPluginList(_ sender: Any?) {
        guard window != nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = L("AU Rack - plugin list.txt")
        panel.allowedContentTypes = [.plainText]
        panel.begin { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            var lines = [
                "# AU Rack — plugin list",
                "#",
                "# PROMPT FOR CLAUDE (or another AI with web search):",
                "# For every plugin below, return ONE JSON object { \"Maker | Name\": [ ... ] } where the array holds:",
                "#  - category ids taken ONLY from this list: \(PluginCategories.allIDs.joined(separator: ", "))",
                "#  - and, when the plugin models a specific piece of hardware or software that its name does not say,",
                "#    one entry \"emulates: Brand Model, Brand Model\" (e.g. \"emulates: Access Virus TI\" for OsTIrus,",
                "#    \"emulates: Roland TB-303\" for Phoscyon). Search the web for makers you do not know. Do not guess:",
                "#    leave \"emulates\" out when the plugin is original.",
                "# Keep the exact \"Maker | Name\" keys. Output only the JSON, to be saved as categories.json and imported",
                "# in AU Rack (Plugin → Import AI Categories…).",
                "#",
                "# Maker | Name | type | AU tags | detected categories | known emulation",
            ]
            for (kind, list) in [("instrument", self.instruments), ("effect", self.effectComponents)] {
                for c in list {
                    let cats = PluginCategories.categories(for: c).sorted().joined(separator: ",")
                    let emu = PluginCategories.emulates(c).joined(separator: ", ")
                    lines.append("\(PluginCategories.key(for: c)) | \(kind) | \(c.allTagNames.joined(separator: ",")) | \(cats) | \(emu)")
                }
            }
            do {
                try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
                self.setStatus(LF("List exported: %@ (%ld plugins)", url.lastPathComponent, self.instruments.count + self.effectComponents.count))
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { self.showError(error) }
        }
    }

    @objc func importCategories(_ sender: Any?) {
        guard window != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = L("Choose the categories.json file generated by Claude")
        panel.begin { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            do {
                let r = try PluginCategories.importUserFile(from: url)
                self.setStatus(LF("AI categories merged: %ld added, %ld updated (%ld plugins in total).",
                                  r.added, r.updated, r.total))
                self.refresh()
            } catch { self.showError(error) }
        }
    }

    @objc func resetCategories(_ sender: Any?) {
        guard let w = window else { return }
        let alert = NSAlert()
        alert.messageText = L("Reset AI categories?")
        alert.informativeText = L("Every imported category and emulation is forgotten. Built-in knowledge stays.")
        alert.alertStyle = .warning
        let reset = alert.addButton(withTitle: L("Reset"))
        let cancel = alert.addButton(withTitle: L("Cancel"))
        // Return = Cancel: the destructive choice needs a deliberate click
        reset.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        if #available(macOS 11.0, *) { reset.hasDestructiveAction = true }
        alert.beginSheetModal(for: w) { [weak self] resp in
            guard resp == .alertFirstButtonReturn else { return }
            do {
                try PluginCategories.resetUserFile()
                self?.setStatus(L("AI categories reset."))
                self?.refresh()
            } catch { self?.showError(error) }
        }
    }

    // MARK: - Editors

    /// Every plugin editor (instrument and effects) opens centred on screen.
    private func openEditor(for slot: Slot) {
        let key = ObjectIdentifier(slot)
        if let wc = pluginWindows[key] {
            wc.centreOnScreen()
            wc.window?.makeKeyAndOrderFront(nil)
            return
        }
        PluginWindowController.make(for: slot) { [weak self] wc in
            guard let self else { return }
            wc.onClose = { [weak self] in self?.pluginWindows[key] = nil }
            self.pluginWindows[key] = wc
            wc.centreOnScreen()
            wc.showWindow(nil)
        }
    }

    private func closeEditor(for slot: Slot) {
        pluginWindows[ObjectIdentifier(slot)]?.destroy()
    }

    private func closeAllEditors() {
        for wc in pluginWindows.values { wc.destroy() }
        pluginWindows.removeAll()
    }

    // MARK: - Sessions

    /// The session type exactly as declared in Info.plist: existing sessions show as AU Rack sessions
    /// in the save / open panels (selectable, their name reusable), not as unknown or JSON files.
    private var sessionType: UTType { UTType(exportedAs: "fr.hjprod.aurack.session", conformingTo: .data) }

    @objc func newSession(_ sender: Any?) {
        closeAllEditors()
        rack.clearAll()
        resetArpToDefault()
        resetDrumsToDefault()
        undo.removeAllActions()
        sessionURL = nil
        window?.title = "AU Rack"
        setStatus(L("New session."))
    }

    /// Session file in use (opened or saved): ⌘S writes straight to it.
    private var sessionURL: URL?

    // MARK: - Session library

    private var currentName: String? { sessionURL.map(SessionLibrary.displayName) }

    /// Save: the macOS save panel, opened on the session library, on the current session's name
    /// (Return + Replace overwrites, a new name makes a new session). Kept read-only as far as macOS
    /// allows: no new folders, no tags — sessions are managed from File ▸ Sessions.
    @objc func saveSession(_ sender: Any?) {
        guard window != nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [sessionType]
        panel.directoryURL = sessionURL?.deletingLastPathComponent() ?? SessionLibrary.folder
        panel.nameFieldStringValue = (currentName ?? L("New session")) + ".aurack"
        panel.isExtensionHidden = true
        panel.canSelectHiddenExtension = false
        panel.canCreateDirectories = false
        panel.showsTagField = false
        panel.begin { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            self.writeSession(to: url)
        }
    }

    /// `manage: false` (bottom-bar LOAD button): the list only. The management items live in
    /// the menu bar (File ▸ Sessions).
    func fillSessionMenu(_ m: NSMenu, manage: Bool = true) {
        m.removeAllItems()
        m.autoenablesItems = false
        let list = SessionLibrary.sessions
        if list.isEmpty {
            m.addItem(BlockMenuItem(L("No sessions in the library yet"), enabled: false) {})
        }
        for url in list {
            let cur = url.standardizedFileURL == sessionURL?.standardizedFileURL
            m.addItem(BlockMenuItem(SessionLibrary.displayName(url), checked: cur) { [weak self] in self?.loadSession(url) })
        }
        guard manage else { return }
        m.addItem(.separator())
        m.addItem(BlockMenuItem(L("Save Session…")) { [weak self] in self?.saveSession(nil) })
        if let url = sessionURL, let name = currentName, FileManager.default.fileExists(atPath: url.path) {
            m.addItem(BlockMenuItem(LF("Rename “%@”…", name)) { [weak self] in self?.renameSession(url) })
            m.addItem(BlockMenuItem(LF("Duplicate “%@”…", name)) { [weak self] in self?.duplicateSession(url) })
            m.addItem(BlockMenuItem(LF("Delete “%@”…", name)) { [weak self] in self?.deleteSession(url) })
        }
        m.addItem(.separator())
        m.addItem(BlockMenuItem(L("Show Library in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([self.sessionURL ?? SessionLibrary.folder])
        })
        m.addItem(BlockMenuItem(L("Change Library Folder…")) { [weak self] in self?.chooseLibraryFolder() })
    }

    private func renameSession(_ url: URL) {
        guard let w = window else { return }
        let old = SessionLibrary.displayName(url)
        NamePrompt.ask(in: w, title: LF("Rename “%@”", old), name: old, ok: L("Rename")) { [weak self] name in
            guard let self, name != old else { return }
            let dest = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension("aurack")
            guard !FileManager.default.fileExists(atPath: dest.path) else {
                self.setStatus(LF("“%@” already exists.", name)); return
            }
            do {
                try FileManager.default.moveItem(at: url, to: dest)
                if url.standardizedFileURL == self.sessionURL?.standardizedFileURL {
                    self.sessionURL = dest
                    self.window?.title = "AU Rack — \(name)"
                }
                RecentSessions.note(dest)
                self.setStatus(LF("Session renamed: %@", name))
            } catch { self.showError(error) }
        }
    }

    private func duplicateSession(_ url: URL) {
        guard let w = window else { return }
        let old = SessionLibrary.displayName(url)
        NamePrompt.ask(in: w, title: LF("Duplicate “%@”", old), name: LF("%@ copy", old), ok: L("Duplicate")) { [weak self] name in
            guard let self else { return }
            let dest = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension("aurack")
            guard !FileManager.default.fileExists(atPath: dest.path) else {
                self.setStatus(LF("“%@” already exists.", name)); return
            }
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                self.setStatus(LF("Session duplicated: %@", name))
            } catch { self.showError(error) }
        }
    }

    private func deleteSession(_ url: URL) {
        guard let w = window else { return }
        let name = SessionLibrary.displayName(url)
        NamePrompt.confirm(in: w, title: LF("Delete “%@”?", name), message: L("The session goes to the Trash."),
                           ok: L("Move to Trash"), destructive: true) { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                if url.standardizedFileURL == self.sessionURL?.standardizedFileURL {
                    self.sessionURL = nil
                    self.window?.title = "AU Rack"
                }
                self.setStatus(LF("Session moved to the Trash: %@", name))
            } catch { self.showError(error) }
        }
    }

    private func chooseLibraryFolder() {
        guard window != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = SessionLibrary.folder
        panel.prompt = L("Choose")
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            SessionLibrary.setFolder(url)
            self?.setStatus(LF("Session library: %@", url.lastPathComponent))
        }
    }

    private func writeSession(to url: URL) {
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted]
            try enc.encode(rack.snapshot()).write(to: url, options: .atomic)
            sessionURL = url
            RecentSessions.note(url)
            window?.title = "AU Rack — \(url.deletingPathExtension().lastPathComponent)"
            setStatus(LF("Session saved: %@", url.deletingPathExtension().lastPathComponent))
        } catch { showError(error) }
    }

    @objc func openSession(_ sender: Any?) {
        guard window != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [sessionType, .json]
        panel.directoryURL = sessionURL?.deletingLastPathComponent() ?? SessionLibrary.folder   // the library
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            self.loadSession(url)
        }
    }

    func loadSession(_ url: URL, completion: (() -> Void)? = nil) {
        do {
            var session = try JSONDecoder().decode(RackSession.self, from: Data(contentsOf: url))
            // Effects come back IN or bypassed as saved; ARP is never recalled muted. DRUMS come back as
            // saved: on, they wait for the first note (AUTOSTART), so nothing starts on its own.
            session.arp?.muted = nil
            RecentSessions.note(url)
            sessionURL = url
            undo.removeAllActions()
            closeAllEditors()
            setStatus(L("Loading session…"))
            rack.restore(session) { [weak self] failed in
                guard let self else { return }
                defer { completion?() }
                self.centreOnScreen()                       // like a new session: centred
                self.window?.title = "AU Rack — \(url.deletingPathExtension().lastPathComponent)"
                if failed.isEmpty {
                    self.setStatus(LF("Session loaded: %@", url.lastPathComponent))
                } else {
                    self.setStatus(L("Session loaded, missing plugins: ") + failed.joined(separator: ", "))
                }
            }
        } catch { showError(error); completion?() }
    }

    // MARK: - Computer keyboard (physical key positions, works on AZERTY and QWERTY)

    private func installKeyboard() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            // Esc = PANIC, in the rack window and in any plugin's window (seen here before the plugin;
            // it still gets the key)
            if let self, e.type == .keyDown, e.keyCode == 53, !e.isARepeat, self.escPanics() {
                self.panic(nil)
                return e.window === self.window ? nil : e
            }
            guard let self, e.window === self.window,
                  NSApp.keyWindow === self.window,
                  self.pickerPopover?.isShown != true,
                  !(NSApp.keyWindow?.firstResponder is NSTextView),
                  e.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                if let self, e.type == .keyUp, let n = self.heldNotes.removeValue(forKey: e.keyCode) {
                    self.rack.sendMIDI(0x80, n, 0)
                }
                return e
            }
            return self.handleKey(e) ? nil : e
        }
    }

    /// Esc panics where it can mean nothing else: the rack window (no search field or picker open)
    /// and the plugins' windows. In the plugin picker, a dialog or a text being typed, Esc stays Esc.
    func escPanics() -> Bool {
        guard let kw = NSApp.keyWindow else { return false }
        if kw === window {
            return pickerPopover?.isShown != true && !(kw.firstResponder is NSTextView)
        }
        return kw.windowController is PluginWindowController
    }

    @objc func panic(_ sender: Any?) {
        for (_, n) in heldNotes { rack.sendMIDI(0x80, n, 0) }
        heldNotes.removeAll()
        rack.panic()
        // shown 5 s, then the message that was there comes back (unless another one came meanwhile)
        let msg = L("Panic: all silent. Play a note to bring the sound back.")
        let before = footer.status == msg ? panicPrevious : footer.status
        panicPrevious = before
        setStatus(msg)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.footer.status == msg else { return }
            self.setStatus(before)
        }
    }
    private var panicPrevious = ""

    private func handleKey(_ e: NSEvent) -> Bool {
        let code = e.keyCode
        if code == 49 { // Space: stop / restart ARP + DRUMS
            if e.type == .keyDown && !e.isARepeat { toggleGroove() }
            return true
        }
        if code == 6 || code == 7 { // Z / X on QWERTY (W / X on AZERTY)
            if e.type == .keyDown && !e.isARepeat {
                octave = max(0, min(8, octave + (code == 6 ? -1 : 1)))
                updateKeyboardHint()
            }
            return true
        }
        guard let off = Self.whiteKeys[code] ?? Self.blackKeys[code] else { return false }
        if e.type == .keyDown {
            if e.isARepeat || heldNotes[code] != nil { return true }
            let n = 12 * (octave + 1) + off
            guard n >= 0 && n <= 127 else { return true }
            heldNotes[code] = UInt8(n)
            rack.sendMIDI(0x90, UInt8(n), 100)
        } else if let n = heldNotes.removeValue(forKey: code) {
            rack.sendMIDI(0x80, n, 0)
        }
        return true
    }

    private func releaseHeldNotes() {
        for n in heldNotes.values { rack.sendMIDI(0x80, n, 0) }
        heldNotes.removeAll()
    }

    // MARK: - Theme

    @objc func setThemeModern(_ sender: Any?) { applyTheme(.modern) }
    @objc func setThemeVintage(_ sender: Any?) { applyTheme(.vintage) }
    @objc func setThemeLexicon(_ sender: Any?) { applyTheme(.lexicon) }

    private func applyTheme(_ t: RackTheme) {
        Rack.theme = t
        window?.backgroundColor = Rack.background
        scroll.backgroundColor = Rack.background
        header.midiLED.color = Rack.lexicon ? Rack.lexiconRed : Rack.amber
        zoom.needsLayout = true
        header.knob.color = Rack.orange
        func mark(_ v: NSView) {
            v.needsLayout = true
            v.needsDisplay = true
            v.subviews.forEach { mark($0) }
        }
        if let content = window?.contentView { mark(content) }
        stack.relayout()
        refresh()
        fitHeight(rackContent: rackContentHeight)          // the header height depends on the theme
        setStatus(t == .vintage ? L("Theme: studio") : (t == .lexicon ? L("Theme: retro") : L("Theme: modern")))
    }

    // MARK: - Window

    func windowDidResignKey(_ notification: Notification) { releaseHeldNotes() }

    func windowWillClose(_ notification: Notification) {
        releaseHeldNotes()
        pickerPopover?.close()
        onClose?()      // audio keeps running: the app folds into the menu bar
    }

    // MARK: - Access from the menu bar

    var instrumentName: String? { rack.instrument.map { "\($0.name) — \($0.manufacturer)" } }
    var activeEffectCount: Int { rack.effects.filter { !$0.bypassed }.count }
    var effectCount: Int { rack.effects.count }
    var isMuted: Bool { volumeBeforeMute != nil }

    // MARK: - Arpeggiator

    var arpEnabled: Bool { rack.arp.isOn }

    /// Full arpeggiator submenu for the menu-bar icon.
    func arpMenu() -> NSMenu {
        ArpMenus.full(rack.arp.settings, tempo: rack.arp.tempo) { [weak self] s in self?.applyArp(s) }
    }

    func toggleArp() {
        var s = rack.arp.settings
        s.enabled.toggle()
        applyArp(s)
    }

    private func applyArp(_ s: Arpeggiator.Settings, quiet: Bool = false) {
        let old = rack.arp.settings
        var cmp = old; cmp.muted = s.muted                  // mutes (Space) are not undo steps
        if cmp != s && startsGesture("arp") {
            undo.registerUndo(withTarget: self) { var o = old; o.muted = $0.rack.arp.settings.muted; $0.applyArp(o, quiet: true) }
            undo.setActionName(L("Arpeggiator"))
        }
        rack.setArp(s)
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: "arpSettings") }
        syncArpUI()
        if quiet { return }
        let rate = Arpeggiator.rates[min(max(s.rate, 0), Arpeggiator.rates.count - 1)].label
        let pattern = Arpeggiator.patterns[min(max(s.pattern, 0), Arpeggiator.patterns.count - 1)].name
        let gate = Arpeggiator.gateDescription(s.gate, rate: s.rate, bpm: rack.arp.tempo.bpm, mode: s.mode)
        setStatus(s.enabled ? LF("Arpeggiator: %@ · %@ · %@%@", s.mode.label, rate, s.mode == .chord ? pattern : "—",
                                 (s.latch ? " · LATCH" : "") + " · gate " + gate)
                            : L("Arpeggiator off"))
    }

    /// Default session (launch without a session, or New Session): the arpeggiator starts from its
    /// factory settings — mode UP, 1/16, 1 octave, gate 50 %, no swing, no latch, switched off.
    /// Only the master tempo is kept. Sessions keep their own arpeggiator settings.
    private func resetArpToDefault() {
        var s = Arpeggiator.Settings()
        if let data = UserDefaults.standard.data(forKey: "arpSettings"),
           let saved = try? JSONDecoder().decode(Arpeggiator.Settings.self, from: data) {
            s.bpm = saved.bpm
        } else {
            s.bpm = rack.arp.settings.bpm
        }
        rack.setArp(s)
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: "arpSettings") }
        syncArpUI()
    }

    /// Default session (launch without a session, or New Session): drums back to factory settings —
    /// groove 4/4 (kick only), kick 55 Hz (A1), decay 1/8, level 70 %, switched off.
    private func resetDrumsToDefault() {
        let d = DrumMachine.Settings()
        rack.setDrums(d)
        if let data = try? JSONEncoder().encode(d) { UserDefaults.standard.set(data, forKey: "drumSettings") }
        syncArpUI()
    }

    /// Default session at launch: arpeggiator and drums back to factory settings.
    private func restoreArpDefaults() {
        resetArpToDefault()
        resetDrumsToDefault()
    }

    // MARK: - Drums

    var drumsEnabled: Bool { rack.drums.isOn }

    func toggleDrums() {
        var s = rack.drums.settings
        s.enabled.toggle()
        applyDrums(s)
    }

    func applyDrums(_ s: DrumMachine.Settings) {
        let old = rack.drums.settings
        var cmp = old; cmp.muted = s.muted
        if cmp != s && startsGesture("drums") {
            undo.registerUndo(withTarget: self) { var o = old; o.muted = $0.rack.drums.settings.muted; $0.applyDrums(o) }
            undo.setActionName(L("Drums"))
        }
        rack.setDrums(s)
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: "drumSettings") }
        syncArpUI()
        let name = DrumMachine.patterns[min(max(s.pattern, 0), DrumMachine.patterns.count - 1)].name
        let bpm = rack.arp.tempo.bpm
        if !s.enabled {
            setStatus(L("Drums off"))
        } else if s.decay != old.decay {
            setStatus(LF("Kick decay: %@", DrumMachine.decayLabel(s.decay, bpm: bpm)) + "   — " + DrumMachine.decayStyle(s.decay))
        } else if s.level != old.level {
            setStatus(LF("Drums level: %ld %%", Int((s.level * 100).rounded())))
        } else if s.tune != old.tune {
            setStatus(LF("Kick: %@", DrumMachine.tuneLabel(s.tune)))      // short: fits every theme
        } else {
            setStatus(LF("Drums: %@ · kick %@", name, DrumMachine.tuneLabel(s.tune)))   // tempo: BPM screen
        }
    }

    /// Drums submenu for the menu-bar icon: everything the module has.
    func drumsMenu() -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        let s = rack.drums.settings
        let apply: (DrumMachine.Settings) -> Void = { [weak self] n in self?.applyDrums(n) }
        m.addItem(BlockMenuItem(L("Drums on"), checked: s.enabled) { [weak self] in self?.toggleDrums() })
        m.addItem(BlockMenuItem(L("Mute"), checked: s.muted == true) { var n = s; n.muted = n.muted == true ? nil : true; apply(n) })
        let arp = rack.arp
        m.addItem(BlockMenuItem(L("Autostart (first note = beat 1)"), checked: arp.autostart) { arp.autostart.toggle() })
        m.addItem(.separator())
        func sub(_ title: String, _ value: String, _ items: [(String, Bool, () -> Void)]) {
            let sm = NSMenu(); sm.autoenablesItems = false
            for (t, on, f) in items { sm.addItem(BlockMenuItem(t, checked: on, handler: f)) }
            let item = NSMenuItem(title: "\(title) : \(value)", action: nil, keyEquivalent: "")
            item.submenu = sm
            m.addItem(item)
        }
        let pat = DrumMachine.patterns[min(max(s.pattern, 0), DrumMachine.patterns.count - 1)]
        sub(L("Pattern"), pat.name, DrumMachine.patterns.enumerated().map { (i, p) in
            (p.name, s.pattern == i, { var n = s; n.pattern = i; apply(n) })
        })
        sub(L("Tune"), DrumMachine.tuneLabel(s.tune), DrumMachine.tuneNotes.map { midi in
            let hz = DrumMachine.hz(midi: midi)
            return (String(format: "%@  ·  %.1f Hz", DrumMachine.noteName(midi), hz), abs(DrumMachine.hz(s.tune) - hz) < 0.3,
                    { var n = s; n.tune = DrumMachine.tuneValue(hz: hz); apply(n) })
        })
        let bpm = rack.arp.tempo.bpm
        sub(L("Decay"), DrumMachine.decayLabel(s.decay, bpm: bpm), DrumMachine.decayDivisions.map { d in
            (d.label + String(format: " · %.2f s", d.sixteenths * 15 / bpm) + "   — " + L(d.style),
             abs(DrumMachine.sixteenths(s.decay) - d.sixteenths) < 0.02,
             { var n = s; n.decay = DrumMachine.decayValue(sixteenths: d.sixteenths); apply(n) })
        })
        sub(L("Level"), "\(Int((s.level * 100).rounded())) %", DrumMachine.levelPresets.map { lv in
            ("\(Int(lv * 100)) %", abs(s.level - lv) < 0.01, { var n = s; n.level = lv; apply(n) })
        })
        let t = rack.arp.tempo
        let tempoItem = NSMenuItem(title: "\(L("Tempo")) : " + (t.external ? LF("%.0f BPM (MIDI clock)", t.bpm)
                                                                          : String(format: "%.0f BPM", rack.arp.settings.bpm)),
                                   action: nil, keyEquivalent: "")
        tempoItem.submenu = ArpMenus.tempo(rack.arp.settings, external: t.external) { [weak self] a in self?.applyArp(a, quiet: true) }
        m.addItem(tempoItem)
        return m
    }

    // MARK: - Space bar: stop / restart the groove

    /// What Space stopped, to restart exactly that (ARP alone, DRUMS alone, or both).

    /// Space: stops whatever runs (ARP and/or DRUMS); pressed again, restarts the same modules
    /// on a fresh downbeat.
    /// Space bar: IN switches of ARP and DRUMS (bypass / mute), not on / off. Everything keeps
    /// running in time underneath, so it comes back exactly on the grid, latched chord included.
    /// Mutes the modules that are playing and remembers them: the next press brings back those
    /// only (one playing → that one; both → both).
    private var spaceMuted: (arp: Bool, drums: Bool)?

    func toggleGroove() {
        var a = rack.arp.settings, d = rack.drums.settings
        guard a.enabled || d.enabled else { setStatus(L("ARP and DRUMS are off")); return }
        let arpPlaying = a.enabled && a.muted != true
        let drumsPlaying = d.enabled && d.muted != true
        // second press: bring back what the first press muted (if nothing was touched meanwhile)
        if let m = spaceMuted, !(m.arp && arpPlaying), !(m.drums && drumsPlaying), m.arp || m.drums {
            spaceMuted = nil
            bringBack(arp: m.arp && a.enabled, drums: m.drums && d.enabled, a, d)
            return
        }
        if arpPlaying || drumsPlaying {
            spaceMuted = (arpPlaying, drumsPlaying)
            if arpPlaying { a.muted = true; applyArp(a, quiet: true) }
            if drumsPlaying { d.muted = true; applyDrums(d) }
            setStatus(L("Groove muted (Space to bring it back)"))
        } else {
            // everything was muted by hand: Space brings back whatever is switched on
            spaceMuted = nil
            bringBack(arp: a.enabled, drums: d.enabled, a, d)
        }
    }

    /// Space, second press: with AUTOSTART, the groove starts again from scratch — the latched
    /// chord is let go and the next chord is beat 1 for the ARP and the DRUMS. AUTOSTART off (or
    /// keys held): everything comes back at once on the running grid, latched chord included.
    private func bringBack(arp: Bool, drums: Bool, _ a: Arpeggiator.Settings, _ d: DrumMachine.Settings) {
        var a = a, d = d
        let waits = rack.resumeGroove()           // before unmuting: no step of the old chord slips out
        if arp { a.muted = nil; applyArp(a, quiet: true) }
        if drums { d.muted = nil; applyDrums(d) }
        setStatus(waits ? L("Waiting for your next chord") : L("Groove back"))
    }

    private func syncArpUI() {
        let s = rack.arp.settings
        let show = s.enabled && rack.instrument != nil
        stack.instrument.arpOn = s.enabled
        if stack.arp.settings != s { stack.arp.settings = s }
        stack.showsArp = show
        let d = rack.drums.settings
        stack.instrument.drumsOn = d.enabled
        if stack.drums.settings != d { stack.drums.settings = d }
        stack.drums.bpm = s.bpm
        footer.tempoR.value = s.bpm == s.bpm.rounded() ? String(format: "%.0f", s.bpm) : String(format: "%.1f", s.bpm)
        stack.showsDrums = d.enabled && rack.instrument != nil
    }

    func openInstrumentEditor() {
        if let s = rack.instrument { openEditor(for: s) }
    }

    /// Effect list (name, bypass) in rack order.
    var effectList: [(name: String, bypassed: Bool)] { rack.effects.map { ($0.name, $0.bypassed) } }

    func openEffectEditor(at index: Int) {
        guard rack.effects.indices.contains(index) else { return }
        openEditor(for: rack.effects[index])
    }

    func toggleMute() {
        let mixer = rack.engine.mainMixerNode
        if let v = volumeBeforeMute {
            mixer.outputVolume = v
            volumeBeforeMute = nil
            setStatus(L("Sound restored"))
        } else {
            volumeBeforeMute = mixer.outputVolume
            mixer.outputVolume = 0
            setStatus(L("Sound muted"))
        }
        header.knob.value = CGFloat(mixer.outputVolume)
    }
}

extension MainWindowController: NSMenuItemValidation {
    // MARK: - Capture

    /// The last 2 minutes (or less) → files in ~/Music/AU Rack/Captures. Copied now, written in the background.
    /// ⌘K. If a reverb or delay tail still rings, the capture waits for it to die out (checked every
    /// 100 ms, at most 15 s), so it is not cut. A note played meanwhile ends the wait — the capture
    /// stops just before that note. ⌘K again while waiting: capture at once.
    @objc func captureNow(_ sender: Any?) {
        guard !capturing else { return }
        if let t = tailTimer { t.invalidate(); tailTimer = nil; finishCapture(from: tailFrom, endAt: nil); return }
        let rec = rack.capture
        let window = Int(0.1 * rec.sampleRate)
        let gate = rec.tailGate()
        guard rec.tailPeak(frames: window) > gate else { finishCapture(from: nil, endAt: nil); return }
        // the 2 minutes are those before ⌘K, whatever the wait
        tailFrom = rec.position - Int(CaptureRecorder.seconds * rec.sampleRate)
        setStatus(L("Capture: waiting for the tail to fade…"))
        let noteBefore = rec.lastNoteOn
        let started = Date()
        var quiet = 0
        tailTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let note = rec.lastNoteOn
            if note != noteBefore {                                   // playing again: stop before it
                t.invalidate(); self.tailTimer = nil; self.finishCapture(from: self.tailFrom, endAt: note); return
            }
            quiet = rec.tailPeak(frames: window) <= gate ? quiet + 1 : 0
            if quiet >= 2 || Date().timeIntervalSince(started) > 15 {
                t.invalidate(); self.tailTimer = nil; self.finishCapture(from: self.tailFrom, endAt: nil)
            }
        }
    }

    private func finishCapture(from: Int?, endAt: Int?) {
        guard !capturing else { return }
        let tracks = CaptureRecorder.selectedTracks
        guard let snap = rack.capture.snapshot(Set(tracks), fxLatency: rack.fxChainLatencyFrames, from: from, endAt: endAt) else {
            setStatus(L("Nothing to capture yet."))
            return
        }
        capturing = true
        let name = rack.instrument?.name ?? ""
        let bpm = rack.arp.settings.bpm
        let sr = snap.sampleRate
        let onBar = CaptureRecorder.startOnBar
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try CaptureRecorder.write(snap, tracks: tracks, instrumentName: name, bpm: bpm, onBar: onBar) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.capturing = false
                switch result {
                case .success(let w) where w.files.isEmpty:
                    self.setStatus(L("Captured: nothing was played."))
                case .success(let w):
                    UserDefaults.standard.set(w.files[0].deletingLastPathComponent().path, forKey: "capture.lastFolder")
                    NotificationCenter.default.post(name: .auRackCaptured, object: nil)
                    let secs = Int((Double(w.frames) / sr).rounded())
                    let dur = String(format: "%d:%02d", secs / 60, secs % 60)
                    self.setStatus(w.files.count == 1 ? LF("Captured: %@ · 1 file", dur)
                                                      : LF("Captured: %@ · %ld files", dur, w.files.count))
                case .failure(let e):
                    self.setStatus(LF("Error: %@", e.localizedDescription))
                }
            }
        }
    }

    /// The last capture's folder, its files selected (ready to drag into Logic); else the captures folder.
    @objc func showCaptures(_ sender: Any?) {
        let fm = FileManager.default
        if let path = UserDefaults.standard.string(forKey: "capture.lastFolder"),
           let files = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: path, isDirectory: true),
                                                   includingPropertiesForKeys: nil, options: .skipsHiddenFiles),
           !files.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(files.sorted { $0.lastPathComponent < $1.lastPathComponent })
            return
        }
        let url = CaptureRecorder.folder
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    /// Turns a track on / off (at least one stays on). Returns its state afterwards.
    private func setCaptureTrack(_ track: CaptureRecorder.Track, on: Bool) -> Bool {
        var sel = CaptureRecorder.selectedTracks
        if on {
            if !sel.contains(track) { sel.append(track) }
        } else if let i = sel.firstIndex(of: track) {
            guard sel.count > 1 else { return true }
            sel.remove(at: i)
        }
        CaptureRecorder.selectedTracks = CaptureRecorder.Track.allCases.filter { sel.contains($0) }
        return on
    }

    /// Right-click on the message display (and File menu): what to keep, capture, show the folder.
    func captureMenu(includeCapture: Bool = true) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let sel = CaptureRecorder.selectedTracks
        // check boxes inside the menu: ticking one leaves the menu open
        for t in CaptureRecorder.Track.allCases {
            let it = NSMenuItem(title: t.menuTitle, action: nil, keyEquivalent: "")
            it.view = MenuCheckboxView(title: t.menuTitle, on: sel.contains(t)) { [weak self] on in
                self?.setCaptureTrack(t, on: on) ?? on
            }
            m.addItem(it)
        }
        m.addItem(.separator())
        // (AUTOSTART is the groove's business: in the DRUMS and ARP tempo menus, not here)
        let bar = NSMenuItem(title: L("Files Aligned to the Bar"), action: nil, keyEquivalent: "")
        bar.view = MenuCheckboxView(title: L("Files Aligned to the Bar"), on: CaptureRecorder.startOnBar) { on in
            CaptureRecorder.startOnBar = on
            return on
        }
        m.addItem(bar)
        if includeCapture {
            m.addItem(.separator())
            let now = NSMenuItem(title: L("Capture Now"), action: #selector(captureNow(_:)), keyEquivalent: "k")
            now.target = self
            m.addItem(now)
            let show = NSMenuItem(title: L("Show Last Capture in Finder"), action: #selector(showCaptures(_:)), keyEquivalent: "K")
            show.target = self                            // ⇧⌘K
            m.addItem(show)
        }
        return m
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(setThemeModern(_:)) { menuItem.state = Rack.theme == .modern ? .on : .off }
        if menuItem.action == #selector(setThemeVintage(_:)) { menuItem.state = Rack.theme == .vintage ? .on : .off }
        if menuItem.action == #selector(setThemeLexicon(_:)) { menuItem.state = Rack.theme == .lexicon ? .on : .off }
        return true
    }
}


// MARK: - Zoom container

/// Holds header, rack and footer at the design width (860 pt) and scales them to the window:
/// its bounds stay 860 wide whatever its frame, so every module keeps its proportions.
final class ZoomView: NSView {
    static let designWidth: CGFloat = 860
    /// Transparent title bar (real points, not scaled).
    static let titleBar: CGFloat = 28
    weak var header: NSView?
    weak var scroll: NSView?
    weak var footer: NSView?

    override var isFlipped: Bool { true }
    var scale: CGFloat { max(frame.width / ZoomView.designWidth, 0.1) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let s = max(newSize.width / ZoomView.designWidth, 0.1)
        setBoundsSize(NSSize(width: ZoomView.designWidth, height: newSize.height / s))
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let top = ZoomView.titleBar / scale
        let hh = RackHeaderView.height, fh = RackFooterView.height
        header?.frame = NSRect(x: 0, y: top, width: w, height: hh)
        footer?.frame = NSRect(x: 0, y: h - fh, width: w, height: fh)
        scroll?.frame = NSRect(x: 0, y: top + hh, width: w, height: max(0, h - fh - top - hh))
    }
}


/// A check box living in a menu: clicking it does not close the menu (CAPTURE tracks).
final class MenuCheckboxView: NSView {
    private let box: NSButton
    private let toggle: (Bool) -> Bool

    init(title: String, on: Bool, toggle: @escaping (Bool) -> Bool) {
        self.toggle = toggle
        box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        box.font = NSFont.menuFont(ofSize: 0)
        box.state = on ? .on : .off
        box.sizeToFit()
        super.init(frame: NSRect(x: 0, y: 0, width: max(230, box.frame.width + 34), height: 24))
        box.target = self
        box.action = #selector(clicked)
        box.frame.origin = NSPoint(x: 14, y: (bounds.height - box.frame.height) / 2)
        addSubview(box)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() {
        box.state = toggle(box.state == .on) ? .on : .off
    }
}
