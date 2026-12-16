import AppKit

// MARK: - Menus (drop-downs of the module, and the menu-bar submenu)

/// NSMenuItem running a closure.
final class BlockMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

enum ArpMenus {
    typealias S = Arpeggiator.Settings

    private static func menu(_ title: String = "") -> NSMenu {
        let m = NSMenu(title: title)
        m.autoenablesItems = false
        return m
    }

    static func mode(_ s: S, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        for mode in Arpeggiator.Mode.displayOrder {
            if mode == .chord { m.addItem(.separator()) }
            let note = mode == .chord ? "  —  " + L("trance gate") : ""
            m.addItem(BlockMenuItem(mode.label + note, checked: s.mode == mode) {
                var n = s; n.select(mode); apply(n)
            })
        }
        return m
    }

    static func pattern(_ s: S, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        for (i, p) in Arpeggiator.patterns.enumerated() {
            let item = BlockMenuItem(p.name, checked: s.pattern == i, enabled: s.mode == .chord) {
                var n = s; n.pattern = i; apply(n)
            }
            let t = NSMutableAttributedString(string: p.name.padding(toLength: 7, withPad: " ", startingAt: 0),
                                              attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)])
            t.append(NSAttributedString(string: p.glyphs, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]))
            item.attributedTitle = t
            m.addItem(item)
        }
        return m
    }

    static func rate(_ s: S, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        let allowed = Arpeggiator.allowedRates(for: s.mode)
        for (i, r) in Arpeggiator.rates.enumerated() where allowed.contains(i) {
            var title = r.label
            if s.mode == .chord { title += ["", "  —  " + L("half-time"), "", "  —  " + L("reference"), "", "  —  " + L("double-time")][i] }
            m.addItem(BlockMenuItem(title, checked: s.rate == i) { var n = s; n.rate = i; apply(n) })
        }
        return m
    }

    static func octaves(_ s: S, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        for o in 1...4 {
            // HARP: 2 to 4 octaves (a harp sweep over a single octave makes no sense)
            m.addItem(BlockMenuItem(o == 1 ? L("1 octave") : LF("%ld octaves", o), checked: s.octaves == o,
                                    enabled: s.mode != .chord && !(s.mode == .harp && o < Arpeggiator.harpMinOctaves)) {
                var n = s; n.octaves = o; apply(n)
            })
        }
        return m
    }

    static func gate(_ s: S, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        for g in Arpeggiator.gatePresets {
            m.addItem(BlockMenuItem(Arpeggiator.gateDescription(g, rate: s.rate, bpm: s.bpm, mode: s.mode), checked: abs(s.gate - g) < 0.01) {
                var n = s; n.gate = g; apply(n)
            })
        }
        return m
    }

    static func swing(_ s: S, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        for w in Arpeggiator.swingPresets {
            m.addItem(BlockMenuItem("\(Int(w * 100)) %", checked: abs(s.swing - w) < 0.01) { var n = s; n.swing = w; apply(n) })
        }
        return m
    }

    static func tempo(_ s: S, external: Bool, _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu()
        if external {
            m.addItem(BlockMenuItem(L("Following the incoming MIDI clock"), enabled: false) {})
            m.addItem(.separator())
        }
        for b in Arpeggiator.tempoPresets {
            m.addItem(BlockMenuItem(String(format: "%.0f BPM", b), checked: !external && abs(s.bpm - b) < 0.05, enabled: !external) {
                var n = s; n.bpm = b; apply(n)
            })
        }
        m.addItem(.separator())
        let arp = AudioRack.shared.arp
        m.addItem(BlockMenuItem(L("Autostart (first note = beat 1)"), checked: arp.autostart) { arp.autostart.toggle() })
        return m
    }

    /// Whole arpeggiator as a submenu (menu-bar icon), for when only the synth window is shown.
    static func full(_ s: S, tempo: (bpm: Double, external: Bool), _ apply: @escaping (S) -> Void) -> NSMenu {
        let m = menu(L("Arpeggiator"))
        m.addItem(BlockMenuItem(L("Arpeggiator on"), checked: s.enabled) { var n = s; n.enabled.toggle(); apply(n) })
        m.addItem(BlockMenuItem(L("Bypass (notes straight through)"), checked: s.muted == true) {
            var n = s; n.muted = n.muted == true ? nil : true; apply(n)
        })
        m.addItem(.separator())
        func sub(_ title: String, _ value: String, _ menu: NSMenu, enabled: Bool = true) {
            let item = NSMenuItem(title: "\(title) : \(value)", action: nil, keyEquivalent: "")
            item.submenu = menu
            item.isEnabled = enabled
            m.addItem(item)
        }
        let pat = Arpeggiator.patterns[min(max(s.pattern, 0), Arpeggiator.patterns.count - 1)]
        sub(L("Mode"), s.mode.label, mode(s, apply))
        sub(L("Pattern"), s.mode == .chord ? pat.name : "—", pattern(s, apply), enabled: s.mode == .chord)
        sub(L("Rate"), Arpeggiator.rates[min(max(s.rate, 0), Arpeggiator.rates.count - 1)].label, rate(s, apply))
        sub(L("Octaves"), s.mode == .chord ? "—" : "\(s.octaves)", octaves(s, apply), enabled: s.mode != .chord)
        sub(s.mode == .harp ? L("Ring") : L("Gate"), "\(Int((s.gate * 100).rounded())) %", gate(s, apply))
        sub(L("Swing"), "\(Int((s.swing * 100).rounded())) %", swing(s, apply), enabled: s.mode != .harp)
        sub(L("Tempo"), tempo.external ? LF("%.0f BPM (MIDI clock)", tempo.bpm) : String(format: "%.0f BPM", s.bpm),
            ArpMenus.tempo(s, external: tempo.external, apply))
        m.addItem(BlockMenuItem(L("Latch"), checked: s.latch) { var n = s; n.latch.toggle(); apply(n) })
        return m
    }
}

// MARK: - Small LCD readout (label + value), themed like the MIX display

/// Click = next value (⇧ = previous), wheel / vertical drag = change, double-click = default.
final class LCDReadout: NSView {
    var label = "" { didSet { needsDisplay = true } }
    var value = "" { didSet { needsDisplay = true } }
    var bright = true { didSet { needsDisplay = true } }
    /// Discrete step (+1 / -1).
    var onStep: ((Int) -> Void)?
    /// Continuous drag (points moved up, fine = ⇧). If nil, drag steps every 12 pt.
    var onDrag: ((CGFloat, Bool) -> Void)?
    var onReset: (() -> Void)?
    /// Click opens this menu (drop-down with every value) instead of stepping.
    var menuProvider: (() -> NSMenu)?
    /// Menu opens above the screen (bottom-bar BPM screen).
    var menuOpensUpward = false

    private var lastY: CGFloat = 0
    private var dragAcc: CGFloat = 0
    private var dragged = false
    private var scrollAcc: CGFloat = 0

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        Rack.drawLCD(r, radius: Rack.vintage ? 3 : 6)
        let on = Rack.displayText, dim = Rack.displayTextDim
        if Rack.lexicon {
            let lh: CGFloat = 5.6, vh: CGFloat = 10.5
            let lw = DotMatrix.width(label.count, height: lh)
            let vw = min(DotMatrix.width(value.count, height: vh), r.width - 4)
            _ = DotMatrix.draw(label, x: r.midX - lw / 2, centerY: r.minY + 9, height: lh, maxWidth: r.width - 4,
                               color: dim, glow: false)
            _ = DotMatrix.draw(value, x: r.midX - vw / 2, centerY: r.maxY - 11, height: vh, maxWidth: r.width - 4,
                               color: bright ? on : dim, glow: bright)
            return
        }
        let labelFont: NSFont = Rack.vintage ? .monospacedSystemFont(ofSize: 7.5, weight: .medium) : Rack.font(7.5, .bold)
        Rack.draw(label, in: NSRect(x: r.minX, y: r.minY + 4, width: r.width, height: 10),
                  Rack.attrs(labelFont, dim, align: .center, kern: 1.2))
        let size: CGFloat = value.count > 4 ? 12 : 14
        let valueFont: NSFont = Rack.vintage ? .monospacedDigitSystemFont(ofSize: size, weight: .medium)
                                             : Rack.mono(size, .semibold)
        Rack.draw(value, in: NSRect(x: r.minX, y: r.minY + 14, width: r.width, height: 18),
                  Rack.attrs(valueFont, bright ? on : dim, glow: bright, align: .center))
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onReset?(); return }
        lastY = event.locationInWindow.y
        dragAcc = 0
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let y = event.locationInWindow.y
        let dy = y - lastY
        lastY = y
        guard dy != 0 else { return }
        dragged = true
        if let onDrag { onDrag(dy, event.modifierFlags.contains(.shift)); return }
        dragAcc += dy
        while dragAcc >= 12 { dragAcc -= 12; onStep?(1) }
        while dragAcc <= -12 { dragAcc += 12; onStep?(-1) }
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragged, event.clickCount < 2 else { return }
        if let menu = menuProvider?() {
            if menuOpensUpward, let last = menu.items.last {
                menu.popUp(positioning: last, at: NSPoint(x: 0, y: -24), in: self)   // last item just above the screen → list goes up
            } else {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
            }
        } else {
            onStep?(event.modifierFlags.contains(.shift) ? -1 : 1)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let d = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)
        if let onDrag { onDrag(d * 0.5, event.modifierFlags.contains(.shift)); return }
        scrollAcc += d
        while scrollAcc >= 10 { scrollAcc -= 10; onStep?(1) }
        while scrollAcc <= -10 { scrollAcc += 10; onStep?(-1) }
    }
}

// MARK: - 16-step pattern display

final class PatternDisplay: NSView {
    var pattern = 0 { didSet { needsDisplay = true } }
    /// Patterns only shape the CHORD mode; dimmed otherwise.
    var enabled = true { didSet { needsDisplay = true } }
    var menuProvider: (() -> NSMenu)?
    /// Menu opens above the screen (bottom-bar BPM screen).
    var menuOpensUpward = false
    /// Used by the drum module: show these steps / this name instead of an arpeggiator pattern.
    var customName: String? { didSet { needsDisplay = true } }
    var customSteps: [Bool]? { didSet { needsDisplay = true } }
    var playhead = -1 { didSet { if playhead != oldValue { needsDisplay = true } } }
    var onStep: ((Int) -> Void)?
    var onReset: (() -> Void)?
    private var scrollAcc: CGFloat = 0

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        Rack.drawLCD(r, radius: Rack.vintage ? 3 : 6)
        let ap = Arpeggiator.patterns[min(max(pattern, 0), Arpeggiator.patterns.count - 1)]
        let p = customSteps.map { Arpeggiator.Pattern(name: customName ?? ap.name, steps: $0) } ?? ap
        let dim = Rack.displayTextDim
        let on = enabled ? Rack.displayText : dim.withAlphaComponent(0.55)
        if Rack.lexicon {
            _ = DotMatrix.draw("PATTERN", x: r.minX + 6, centerY: r.minY + 9, height: 5.6, maxWidth: 60, color: dim, glow: false)
            let w = DotMatrix.width(p.name.count, height: 5.6)
            _ = DotMatrix.draw(p.name, x: r.maxX - 6 - w, centerY: r.minY + 9, height: 5.6, maxWidth: 60, color: on, glow: true)
        } else {
            let lf: NSFont = Rack.vintage ? .monospacedSystemFont(ofSize: 7.5, weight: .medium) : Rack.font(7.5, .bold)
            Rack.draw("PATTERN", in: NSRect(x: r.minX + 7, y: r.minY + 4, width: 60, height: 10), Rack.attrs(lf, dim, kern: 1.2))
            Rack.draw(p.name, in: NSRect(x: r.minX + 7, y: r.minY + 3, width: r.width - 14, height: 11),
                      Rack.attrs(Rack.vintage ? .monospacedSystemFont(ofSize: 8.5, weight: .semibold) : Rack.mono(8.5, .bold),
                                 on, glow: true, align: .right, kern: 0.8))
        }
        // 16 cells, grouped by beats
        let left = r.minX + 7, right = r.maxX - 7
        let gapBeat: CGFloat = 3, gapStep: CGFloat = 1.5
        let cellW = (right - left - 3 * gapBeat - 12 * gapStep) / 16
        let cy = r.minY + 17, ch = r.height - 22
        var x = left
        for i in 0..<16 {
            let lvl = p.levels[i]
            let lit = lvl > 0
            let h = lit ? max(3, ch * CGFloat(lvl)) : ch
            let cell = NSRect(x: x, y: cy + ch - h, width: cellW, height: h)   // accent = taller bar
            let isHead = enabled && i == playhead
            let color: NSColor = lit ? (isHead ? on : on.withAlphaComponent(0.55)) : dim.withAlphaComponent(isHead ? 0.45 : 0.16)
            if isHead && lit {
                NSGraphicsContext.saveGraphicsState()
                let sh = NSShadow(); sh.shadowColor = on.withAlphaComponent(0.7); sh.shadowBlurRadius = 6; sh.set()
                color.setFill()
                NSBezierPath(roundedRect: cell, xRadius: 1.5, yRadius: 1.5).fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                color.setFill()
                NSBezierPath(roundedRect: cell, xRadius: 1.5, yRadius: 1.5).fill()
            }
            x += cellW + (i % 4 == 3 ? gapBeat : gapStep)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard enabled else { return }
        if event.clickCount == 2 { onReset?(); return }
        if let menu = menuProvider?() {
            if menuOpensUpward, let last = menu.items.last {
                menu.popUp(positioning: last, at: NSPoint(x: 0, y: -24), in: self)   // last item just above the screen → list goes up
            } else {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
            }
        } else {
            onStep?(event.modifierFlags.contains(.shift) ? -1 : 1)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard enabled else { return }
        scrollAcc += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)
        while scrollAcc >= 10 { scrollAcc -= 10; onStep?(1) }
        while scrollAcc <= -10 { scrollAcc += 10; onStep?(-1) }
    }
}

// MARK: - Arpeggiator module (1U, unfolds under the instrument when ARP is on)

/// Tempo by drag / wheel: 1 BPM steps (whole numbers), 0.1 BPM with ⇧. One step every 4 px (one wheel notch).
final class TempoDragger {
    private var acc: CGFloat = 0
    func next(_ bpm: Double, _ dy: CGFloat, fine: Bool) -> Double? {
        acc += dy
        let n = Int(acc / 4)
        guard n != 0 else { return nil }
        acc -= CGFloat(n) * 4
        let v = fine ? ((bpm * 10).rounded() + Double(n)) / 10
                     : (n > 0 ? bpm.rounded(.down) : bpm.rounded(.up)) + Double(n)
        return min(max(v, 30), 300)
    }
}

/// IN switch of the ARP / DRUMS modules: same look and place as the effects' switch, mirrored to the right.
func moduleSwitchFrame(in bounds: NSRect) -> NSRect {
    let cy = bounds.height / 2
    let studio = Rack.vintage && !Rack.lexicon
    let size = studio ? NSSize(width: 34, height: 36) : (Rack.vintage ? NSSize(width: 46, height: 22) : NSSize(width: 40, height: 22))
    let right = bounds.width - (Rack.vintage ? 56 : 18)
    return NSRect(x: right - size.width, y: cy - size.height / 2, width: size.width, height: size.height)
}

/// Right end of the knobs + BPM block of the ARP / DRUMS modules (hardware themes): a fixed
/// distance before the IN switch, so both BPM screens line up.
func moduleRightBlockEnd(in bounds: NSRect) -> CGFloat {
    moduleSwitchFrame(in: bounds).minX - 20
}

/// Common column grid of the ARP and DRUMS modules on the hardware themes, from the right:
/// BPM screen, a wide column (LATCH / LEVEL), then two knob columns (SWING / DECAY, GATE / TUNE).
/// Same pitch everywhere, so the knobs and screens of both modules line up.
struct ModuleGrid {
    let bpm: NSRect, wide: NSRect, col2: NSRect, col1: NSRect
    init(bounds: NSRect) {
        let cy = bounds.height / 2, gap: CGFloat = 8, knobW: CGFloat = 54, wideW: CGFloat = 78
        let end = moduleRightBlockEnd(in: bounds)
        // Studio: the section frame starts lower (its top edge carries the title) → knobs centred
        // in the frame, same room above the knob and below its label
        let ky = cy - 27 + (Rack.lexicon ? 0 : 3)
        bpm = .zero                                       // tempo: master BPM screen in the header
        wide = NSRect(x: end - wideW, y: ky, width: wideW, height: 54)
        col2 = NSRect(x: wide.minX - gap - knobW, y: ky, width: knobW, height: 54)
        col1 = NSRect(x: col2.minX - gap - knobW, y: ky, width: knobW, height: 54)
    }
}

final class ArpUnitView: NSView {
    static let height: CGFloat = 68

    var settings = Arpeggiator.Settings() { didSet { sync() } }
    var onChange: ((Arpeggiator.Settings) -> Void)?
    /// Live tempo shown on the display (internal or MIDI clock).
    var tempo: (bpm: Double, external: Bool) = (120, false) {
        didSet { if tempo.bpm != oldValue.bpm || tempo.external != oldValue.external { syncTempo() } }
    }

    let modeR = LCDReadout()
    let patternD = PatternDisplay()
    let rateR = LCDReadout()
    let octR = LCDReadout()
    let gateK = KnobView()
    let swingK = KnobView()
    let latchB = HWButton("LATCH")
    let latchLED = LEDButton()
    let tempoR = LCDReadout()
    let power = LEDButton()
    private let tempoDrag = TempoDragger()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [modeR, patternD, rateR, octR, gateK, swingK, latchLED, latchB, tempoR, power] as [NSView] { addSubview(v) }
        power.style = .toggle
        power.color = Rack.orange
        power.toolTip = L("IN: arpeggiator on / bypass (notes go straight to the instrument, the arpeggio stays in time)")
        power.onToggle = { [weak self] on in self?.edit { $0.muted = on ? nil : true } }
        latchB.showsLED = false          // LED beside the button, like ARP / DRUMS
        latchLED.style = .led
        latchLED.interactive = false
        modeR.label = "MODE"
        rateR.label = "RATE"
        octR.label = "OCT"
        gateK.label = "GATE"
        gateK.studioCap = .red; swingK.studioCap = .slate
        swingK.label = "SWING"
        gateK.defaultValue = (0.5 - 0.05) / 0.95
        swingK.defaultValue = 0

        let order = Arpeggiator.Mode.displayOrder
        modeR.onStep = { [weak self] d in
            self?.edit {
                // end stops: UP … CHORD (a long click stops at the end instead of going round)
                let i = order.firstIndex(of: $0.mode) ?? 0
                let j = min(max(i + d, 0), order.count - 1)
                if j != i { $0.select(order[j]) }
            }
        }
        modeR.onReset = { [weak self] in self?.edit { $0.select(.up) } }
        let pats = Arpeggiator.patterns.count
        patternD.onStep = { [weak self] d in self?.edit { $0.pattern = ($0.pattern + d + pats) % pats } }
        patternD.onReset = { [weak self] in self?.edit { $0.pattern = 0 } }
        rateR.onStep = { [weak self] d in
            self?.edit {
                let allowed = Arpeggiator.allowedRates(for: $0.mode)
                let i = allowed.firstIndex(of: $0.rate) ?? 0
                $0.rate = allowed[min(max(i + d, 0), allowed.count - 1)]
            }
        }
        rateR.onReset = { [weak self] in self?.edit { $0.rate = 3 } }
        rateR.toolTip = nil
        octR.onStep = { [weak self] d in
            self?.edit {
                let lo = $0.mode == .harp ? Arpeggiator.harpMinOctaves : 1       // HARP: 2…4
                let span = 4 - lo + 1
                $0.octaves = ($0.octaves - lo + d + span) % span + lo
            }
        }
        octR.onReset = { [weak self] in self?.edit { $0.octaves = $0.mode == .harp ? 4 : 1 } }
        // GATE clicks on 25 / 50 / 75 / 90 / 100 % of the step; RING (HARP) turns smoothly
        gateK.snap = { [weak self] v in
            if self?.settings.mode == .harp { return v }
            let g = 0.05 + 0.95 * Double(v)
            let best = Arpeggiator.gatePresets.min { abs($0 - g) < abs($1 - g) } ?? 0.5
            return CGFloat((best - 0.05) / 0.95)
        }
        gateK.onChange = { [weak self] v in self?.edit { $0.gate = 0.05 + 0.95 * Double(v) } }
        swingK.onChange = { [weak self] v in self?.edit { $0.swing = Double(v) } }
        latchB.onClick = { [weak self] in self?.edit { $0.latch.toggle() } }
        tempoR.onDrag = { [weak self] dy, fine in
            guard let self, let v = self.tempoDrag.next(self.settings.bpm, dy, fine: fine) else { return }
            self.edit { $0.bpm = v }
        }
        tempoR.onReset = { [weak self] in self?.edit { $0.bpm = 120 } }

        // Click = drop-down with every value (wheel / drag still step through them)
        let apply: (Arpeggiator.Settings) -> Void = { [weak self] n in self?.edit { $0 = n } }
        modeR.menuProvider = { [weak self] in ArpMenus.mode(self?.settings ?? .init(), apply) }
        patternD.menuProvider = { [weak self] in ArpMenus.pattern(self?.settings ?? .init(), apply) }
        rateR.menuProvider = { [weak self] in ArpMenus.rate(self?.settings ?? .init(), apply) }
        octR.menuProvider = { [weak self] in ArpMenus.octaves(self?.settings ?? .init(), apply) }
        tempoR.menuProvider = { [weak self] in
            ArpMenus.tempo(self?.settings ?? .init(), external: self?.tempo.external ?? false, apply)
        }
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func edit(_ f: (inout Arpeggiator.Settings) -> Void) {
        var s = settings
        f(&s)
        s.bpm = min(max(s.bpm, 30), 300)
        if !Arpeggiator.allowedRates(for: s.mode).contains(s.rate) { s.rate = 3 }
        settings = s
        onChange?(s)
    }

    private func sync() {
        modeR.value = settings.mode.label
        patternD.pattern = settings.pattern
        patternD.enabled = settings.mode == .chord
        patternD.toolTip = settings.mode == .chord ? L("Trance gate pattern — click for the list")
                                                   : L("Patterns shape the CHORD mode")
        rateR.value = Arpeggiator.rates[min(max(settings.rate, 0), Arpeggiator.rates.count - 1)].label
        octR.value = "\(settings.octaves)"
        rateR.toolTip = settings.mode == .chord ? L("CHORD mode: 1/8 half-time · 1/16 reference · 1/32 double-time") : nil
        octR.bright = settings.mode != .chord
        octR.toolTip = settings.mode == .chord ? L("Octaves are not used in CHORD mode") : nil
        gateK.value = CGFloat((settings.gate - 0.05) / 0.95)
        swingK.value = CGFloat(settings.swing)
        // HARP: GATE is how long the strings ring (RING); SWING stays at 0, dimmed
        let harp = settings.mode == .harp
        if gateK.label != (harp ? "RING" : "GATE") { gateK.label = harp ? "RING" : "GATE"; gateK.needsDisplay = true }
        gateK.toolTip = (harp ? "Ring " : "Gate ") + Arpeggiator.gateDescription(settings.gate, rate: settings.rate, bpm: settings.bpm, mode: settings.mode)
        swingK.alphaValue = harp ? 0.35 : 1
        swingK.toolTip = harp ? L("No swing in HARP mode: a harp sweep keeps its strings even")
                              : LF("Swing %ld %%", Int((settings.swing * 100).rounded()))
        latchB.primary = settings.latch
        latchLED.isOn = settings.latch
        power.isOn = settings.muted != true
        needsDisplay = true
        syncTempo()
    }

    private func syncTempo() {
        tempoR.label = tempo.external ? "EXT" : "BPM"
        tempoR.value = tempo.external ? String(format: "%.0f", tempo.bpm) : String(format: settings.bpm.rounded() == settings.bpm ? "%.0f" : "%.1f", settings.bpm)
        tempoR.bright = true
        tempoR.toolTip = tempo.external ? L("Following the incoming MIDI clock")
                                        : L("Drag or scroll: 1 BPM steps (⇧ = 0.1) · double-click = 120")
    }

    private var x0: CGFloat { Rack.vintage ? 58 : 26 }

    override func layout() {
        super.layout()
        gateK.color = Rack.orange
        swingK.color = Rack.orange
        let cy = bounds.height / 2
        var x = x0 + (Rack.vintage ? 0 : 50)
        func place(_ v: NSView, _ w: CGFloat, _ h: CGFloat) {
            v.frame = NSRect(x: x, y: cy - h / 2, width: w, height: h)
            x += w + 8
        }
        place(modeR, 58, 34)
        place(patternD, 134, 34)
        place(rateR, 54, 34)
        place(octR, 40, 34)
        // hardware themes: knobs → BPM pushed to the right, ending at the same place on ARP and
        // DRUMS (BPM screens aligned) and clear of the section title in the middle
        if Rack.vintage {
            let g = ModuleGrid(bounds: bounds)
            gateK.frame = g.col1
            swingK.frame = g.col2
            latchLED.frame = NSRect(x: g.wide.minX, y: cy - 7, width: 14, height: 14)
            latchB.frame = NSRect(x: g.wide.maxX - 62, y: cy - 13, width: 62, height: 26)
            tempoR.isHidden = true
        } else {
            place(gateK, 50, 54)
            place(swingK, 54, 54)          // "SWING" is the widest label (kerned): room for it on every theme
            latchLED.frame = NSRect(x: x, y: cy - 7, width: 14, height: 14)
            x += 16
            place(latchB, 62, 26)
            tempoR.isHidden = true
        }
        power.color = Rack.orange
        power.frame = moduleSwitchFrame(in: bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: cardInset, dy: cardInset)
        Rack.screwSeed = Rack.seed("arp")
        Rack.drawCard(card)
        Rack.drawAccentEdge(card, color: settings.muted == true ? Rack.orange.withAlphaComponent(0.3) : Rack.orange)
        let cy = bounds.height / 2
        if Rack.vintage {
            let studio = !Rack.lexicon
            Rack.drawSection(NSRect(x: 44, y: studio ? 9 : 6, width: bounds.width - 88, height: bounds.height - (studio ? 14 : 12)),
                             title: studio ? "ARPEGGIATOR" : nil)
        } else {
            Rack.draw("ARP", in: NSRect(x: x0, y: cy - 8, width: 44, height: 16),
                      Rack.attrs(Rack.font(11, .bold), Rack.orange, kern: 2))
        }
    }
}


// MARK: - Drum module (1U, unfolds under the instrument / ARP when DRUMS is on)

final class DrumUnitView: NSView {
    static let height: CGFloat = 68

    var settings = DrumMachine.Settings() { didSet { sync() } }
    var onChange: ((DrumMachine.Settings) -> Void)?
    /// Shared tempo (the arpeggiator's BPM) and whether it follows the MIDI clock.
    var bpm = 120.0 { didSet { if bpm != oldValue { syncTempo() } } }
    var external = false { didSet { if external != oldValue { syncTempo() } } }
    var onBPM: ((Double) -> Void)?

    let power = LEDButton()
    private let tempoDrag = TempoDragger()
    let patternD = PatternDisplay()
    let tuneK = KnobView()
    let decayK = KnobView()
    let levelK = KnobView()
    let tempoR = LCDReadout()
    /// One button per groove (the selected one is lit): faster than a menu while playing.
    let patternButtons: [HWButton] = ["4/4", "+HAT", "+CLAP", "FULL"].map { HWButton($0) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [patternD, tuneK, decayK, levelK, tempoR] as [NSView] { addSubview(v) }
        for (i, b) in patternButtons.enumerated() {
            addSubview(b)
            b.showsLED = false
            // the lit (playing) groove again → mute; any groove while muted → back in, on that groove
            b.onClick = { [weak self] in
                self?.edit { s in
                    if s.muted == true { s.muted = nil; s.pattern = i }
                    else if s.pattern == i { s.muted = true }
                    else { s.pattern = i }
                }
            }
        }
        tuneK.label = "TUNE"; decayK.label = "DECAY"; levelK.label = "LEVEL"
        tuneK.studioCap = .white; decayK.studioCap = .slate; levelK.studioCap = .red
        tuneK.defaultValue = 0.4286; decayK.defaultValue = CGFloat(DrumMachine.defaultDecay); levelK.defaultValue = 0.7
        let n = DrumMachine.patterns.count
        patternD.onStep = { [weak self] d in self?.edit { $0.pattern = ($0.pattern + d + n) % n } }
        patternD.onReset = { [weak self] in self?.edit { $0.pattern = 1 } }
        // no drop-down any more: the buttons choose; the display shows the groove and where it is
        // TUNE clicks on semitones (E1 … D2)
        tuneK.snap = { v in
            let f = DrumMachine.hz(Double(v))
            let midi = min(max(Int((69 + 12 * log2(f / 440)).rounded()), DrumMachine.tuneNotes.first!), DrumMachine.tuneNotes.last!)
            return CGFloat(DrumMachine.tuneValue(hz: DrumMachine.hz(midi: midi)))
        }
        tuneK.onChange = { [weak self] v in self?.edit { $0.tune = Double(v) } }
        decayK.onChange = { [weak self] v in self?.edit { $0.decay = Double(v) } }
        // DECAY clicks on note lengths (1/32 … 1/2), ⇧ for anything in between
        decayK.snap = { v in
            let s = DrumMachine.sixteenths(Double(v))
            let n = DrumMachine.decayDivisions.min { abs(log($0.sixteenths / s)) < abs(log($1.sixteenths / s)) }!
            return CGFloat(DrumMachine.decayValue(sixteenths: n.sixteenths))
        }
        levelK.onChange = { [weak self] v in self?.edit { $0.level = Double(v) } }
        tempoR.onDrag = { [weak self] dy, fine in
            guard let self, !self.external, let v = self.tempoDrag.next(self.bpm, dy, fine: fine) else { return }
            self.onBPM?(v)
        }
        addSubview(power)
        power.style = .toggle
        power.color = Rack.orange
        power.toolTip = L("IN: drums on / mute (the groove keeps running in time)")
        power.onToggle = { [weak self] on in self?.edit { $0.muted = on ? nil : true } }
        tempoR.onReset = { [weak self] in self?.onBPM?(120) }
        tempoR.menuProvider = { [weak self] in
            var s = Arpeggiator.Settings(); s.bpm = self?.bpm ?? 120
            return ArpMenus.tempo(s, external: self?.external ?? false) { n in self?.onBPM?(n.bpm) }
        }
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func edit(_ f: (inout DrumMachine.Settings) -> Void) {
        var s = settings
        f(&s)
        settings = s
        onChange?(s)
    }

    private func sync() {
        let p = DrumMachine.patterns[min(max(settings.pattern, 0), DrumMachine.patterns.count - 1)]
        patternD.customName = p.name
        patternD.customSteps = p.kick
        patternD.toolTip = L("Groove playing · scroll to change")
        for (i, b) in patternButtons.enumerated() {
            b.primary = settings.muted != true && i == settings.pattern      // all dark while muted
            b.toolTip = DrumMachine.patterns[i].name + " · " + (settings.muted == true ? L("click: drums back in on this groove")
                        : i == settings.pattern ? L("click again: mute the drums") : L("click: switch groove"))
        }
        tuneK.value = CGFloat(settings.tune)
        decayK.value = CGFloat(settings.decay)
        levelK.value = CGFloat(settings.level)
        tuneK.toolTip = DrumMachine.tuneLabel(settings.tune)
        decayK.toolTip = L("Kick length (tempo-locked): ") + DrumMachine.decayLabel(settings.decay, bpm: bpm) + " — " + DrumMachine.decayStyle(settings.decay)
        levelK.toolTip = "\(Int((settings.level * 100).rounded())) %"
        power.isOn = settings.muted != true
        needsDisplay = true
        syncTempo()
    }

    private func syncTempo() {
        decayK.toolTip = L("Kick length (tempo-locked): ") + DrumMachine.decayLabel(settings.decay, bpm: bpm) + " — " + DrumMachine.decayStyle(settings.decay)
        tempoR.label = external ? "EXT" : "BPM"
        tempoR.value = String(format: bpm.rounded() == bpm || external ? "%.0f" : "%.1f", bpm)
        tempoR.toolTip = external ? L("Following the incoming MIDI clock")
                                  : L("Same tempo as the arpeggiator · drag or scroll: 1 BPM steps (⇧ = 0.1) · click for presets")
    }

    private var x0: CGFloat { Rack.vintage ? 58 : 26 }

    override func layout() {
        super.layout()
        for k in [tuneK, decayK, levelK] { k.color = Rack.orange }
        let cy = bounds.height / 2
        var x = x0 + (Rack.vintage ? 0 : 62)
        func place(_ v: NSView, _ w: CGFloat, _ h: CGFloat) {
            v.frame = NSRect(x: x, y: cy - h / 2, width: w, height: h)
            x += w + 8
        }
        for b in patternButtons { place(b, 48, 26); x -= 4 }
        x += 4
        place(patternD, 134, 34)
        if Rack.vintage {
            let g = ModuleGrid(bounds: bounds)
            tuneK.frame = g.col1                          // under GATE
            decayK.frame = g.col2                         // under SWING
            levelK.frame = NSRect(x: g.wide.midX - 27, y: g.wide.minY, width: 54, height: 54)
            tempoR.isHidden = true
        } else {
            x += 2                                        // modern: BPM screen exactly under the ARP's (600 pt)
            place(tuneK, 44, 54)
            place(decayK, 44, 54)
            place(levelK, 44, 54)
            tempoR.isHidden = true
        }
        power.color = Rack.orange
        power.frame = moduleSwitchFrame(in: bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: cardInset, dy: cardInset)
        Rack.screwSeed = Rack.seed("drums")
        Rack.drawCard(card)
        Rack.drawAccentEdge(card, color: settings.muted == true ? Rack.orange.withAlphaComponent(0.3) : Rack.orange)
        let cy = bounds.height / 2
        if Rack.vintage {
            let studio = !Rack.lexicon
            Rack.drawSection(NSRect(x: 44, y: studio ? 9 : 6, width: bounds.width - 88, height: bounds.height - (studio ? 14 : 12)),
                             title: studio ? "DRUMS" : nil)
        } else {
            Rack.draw("DRUMS", in: NSRect(x: x0, y: cy - 8, width: 60, height: 16),
                      Rack.attrs(Rack.font(11, .bold), Rack.orange, kern: 2))
        }
    }
}
