import AppKit

extension NSPasteboard.PasteboardType {
    static let rackRow = NSPasteboard.PasteboardType("fr.hjprod.aurack.row")
}

private func snapshot(of view: NSView) -> NSImage {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return NSImage(size: view.bounds.size) }
    view.cacheDisplay(in: view.bounds, to: rep)
    let img = NSImage(size: view.bounds.size)
    img.addRepresentation(rep)
    return img
}

let cardInset: CGFloat = 1      // inset of the card drawing inside the view

// MARK: - Instrument module

final class InstrumentUnitView: NSView {
    static let height: CGFloat = 136

    var name: String? { didSet { updateState() } }
    var screwSalt: UInt64 = 0 { didSet { if screwSalt != oldValue { needsDisplay = true } } }
    var maker = ""
    let keyboard = MiniKeyboardView()
    let editB = HWButton(L("Edit"))
    let changeB = HWButton(L("Change"))
    let removeB = HWButton(L("Remove"))
    let arpB = HWButton("ARP")
    let arpLED = LEDButton()
    let drumsB = HWButton("DRUMS")
    let drumsLED = LEDButton()
    var onDrums: (() -> Void)?
    var drumsOn = false { didSet { drumsB.primary = drumsOn; if !drumsOn { drumsLED.isOn = false } } }
    var onEdit: (() -> Void)?
    var onChange: (() -> Void)?
    var onRemove: (() -> Void)?
    var onArp: (() -> Void)?
    /// ARP button lit + module unfolded.
    var arpOn = false { didSet { arpB.primary = arpOn; if !arpOn { arpLED.isOn = false } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [keyboard, editB, changeB, removeB, arpB, arpLED, drumsB, drumsLED] as [NSView] { addSubview(v) }
        drumsB.onClick = { [weak self] in self?.onDrums?() }
        drumsB.toolTip = L("Kick / hat / clap groove on the arpeggiator's tempo")
        drumsLED.style = .led
        drumsLED.interactive = false
        drumsLED.isOn = false
        editB.onClick = { [weak self] in self?.onEdit?() }
        changeB.onClick = { [weak self] in self?.onChange?() }
        removeB.onClick = { [weak self] in self?.onRemove?() }
        arpB.onClick = { [weak self] in self?.onArp?() }
        arpB.toolTip = L("Arpeggiator / trance gate")
        arpB.showsLED = false        // its LED is the separate one next to it
        drumsB.showsLED = false
        arpLED.style = .led
        arpLED.interactive = false
        arpLED.isOn = false
        updateState()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func updateState() {
        let empty = name == nil
        editB.isHidden = empty
        removeB.isHidden = empty
        arpB.isHidden = empty
        arpLED.isHidden = empty
        drumsB.isHidden = empty
        drumsLED.isHidden = empty
        changeB.title = empty ? L("＋  Load instrument") : L("Change")
        changeB.primary = empty
        needsLayout = true
        needsDisplay = true
    }

    private var textWidth: CGFloat { min(420, max(394, bounds.width * 0.44)) }

    private var x0: CGFloat { Rack.vintage ? 58 : 26 }
    private var rightMargin: CGFloat { Rack.vintage ? 56 : 22 }

    override func layout() {
        super.layout()
        let y: CGFloat = 96
        if name == nil {
            changeB.frame = NSRect(x: x0, y: y, width: 210, height: 26)
        } else {
            editB.frame = NSRect(x: x0, y: y, width: 68, height: 26)
            changeB.frame = NSRect(x: x0 + 74, y: y, width: 80, height: 26)
            removeB.frame = NSRect(x: x0 + 160, y: y, width: 74, height: 26)
            arpLED.frame = NSRect(x: x0 + 240, y: y + 6, width: 14, height: 14)
            arpB.frame = NSRect(x: x0 + 256, y: y, width: 50, height: 26)
            drumsLED.frame = NSRect(x: x0 + 312, y: y + 6, width: 14, height: 14)
            drumsB.frame = NSRect(x: x0 + 328, y: y, width: 66, height: 26)
        }
        let kx = x0 + textWidth + 20
        keyboard.frame = Rack.vintage
            ? NSRect(x: kx + 4, y: 32, width: max(140, bounds.width - rightMargin - kx - 4), height: 88)
            : NSRect(x: kx, y: 38, width: max(140, bounds.width - rightMargin - kx), height: 84)
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: cardInset, dy: cardInset)
        Rack.screwSeed = Rack.seed("instrument") ^ screwSalt
        Rack.drawCard(card, radius: 12, top: Rack.hex(0x33281F), bottom: Rack.hex(0x251D18))
        Rack.drawAccentEdge(card, color: Rack.orange, radius: 12)
        if Rack.vintage {
            let h = bounds.height
            Rack.drawSection(NSRect(x: 44, y: 10, width: keyboard.frame.minX - 56, height: h - 17), title: "Instrument")
            Rack.drawSection(NSRect(x: keyboard.frame.minX - 10, y: 10, width: bounds.width - 44 - keyboard.frame.minX + 10, height: h - 17),
                             title: "MIDI In")
            Rack.drawLCD(NSRect(x: x0 - 6, y: 32, width: textWidth + 6, height: 54))
        } else {
            Rack.draw("INSTRUMENT", in: NSRect(x: x0, y: 16, width: 200, height: 14),
                      Rack.attrs(Rack.font(9.5, .bold), Rack.orange, kern: 2))
            Rack.draw("MIDI IN", in: NSRect(x: keyboard.frame.minX, y: 16, width: 200, height: 14),
                      Rack.attrs(Rack.font(9.5, .bold), Rack.textDim, kern: 2))
        }
        let nameColor = Rack.vintage ? Rack.displayText : Rack.text
        let subColor = Rack.vintage ? Rack.displayTextDim : Rack.textDim
        if Rack.vintage && !Rack.lexicon {
            Rack.draw(name ?? L("No instrument"), in: NSRect(x: x0, y: 38, width: textWidth - 10, height: 28),
                      Rack.attrs(.systemFont(ofSize: 21, weight: .medium), name == nil ? Rack.displayTextDim : Rack.displayText,
                                 glow: name != nil))
            Rack.draw(name == nil ? L("MIDI OR COMPUTER KEYBOARD") : maker.uppercased(), in: NSRect(x: x0, y: 66, width: textWidth - 10, height: 15),
                      Rack.attrs(.monospacedSystemFont(ofSize: 10, weight: .regular), Rack.displayTextDim, kern: 0.5))
        } else if Rack.vintage {
            let n = name ?? L("-- NO INSTRUMENT --")
            DotMatrix.draw(n, x: x0, centerY: 51, height: 19.6, maxWidth: textWidth - 10, color: Rack.displayText)
            DotMatrix.draw(name == nil ? L("MIDI / COMPUTER KEYBOARD") : maker.uppercased(), x: x0, centerY: 74, height: 9.1,
                           maxWidth: textWidth - 10, color: Rack.displayTextDim, glow: false)
        } else if let name {
            Rack.draw(name, in: NSRect(x: x0, y: 38, width: textWidth - 8, height: 30),
                      Rack.attrs(Rack.vintage ? Rack.mono(19, .bold) : Rack.font(24, .bold), nameColor, glow: Rack.vintage))
            Rack.draw(Rack.vintage ? maker.uppercased() : maker, in: NSRect(x: x0, y: 67, width: textWidth - 8, height: 18),
                      Rack.attrs(Rack.vintage ? Rack.mono(11, .medium) : Rack.font(13, .regular), subColor))
        } else {
            Rack.draw(L("No instrument"), in: NSRect(x: x0, y: 40, width: textWidth - 8, height: 28),
                      Rack.attrs(Rack.font(22, .semibold), Rack.vintage ? subColor : Rack.textFaint))
            Rack.draw(L("Play from a MIDI or computer keyboard once loaded"), in: NSRect(x: x0, y: 68, width: textWidth - 8, height: 18),
                      Rack.attrs(Rack.font(12, .regular), Rack.vintage ? subColor : Rack.textFaint))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else { return }
        if name == nil { onChange?() } else { onEdit?() }
    }
}

// MARK: - MIX readout (small display next to the MIX knob)

final class MixReadout: NSView {
    var mix: CGFloat = 1 { didSet { needsDisplay = true } }
    var onReset: (() -> Void)?
    /// Scroll / drag on the display drive the knob too.
    weak var knob: KnobView?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        Rack.drawLCD(r, radius: Rack.vintage ? 3 : 6)
        let pct = Int((mix * 100).rounded())
        let series = pct >= 100
        let label = series ? L("SERIES") : "MIX"
        let value = "\(pct)%"
        let on = Rack.displayText
        let dim = Rack.displayTextDim
        if Rack.lexicon {
            let lh: CGFloat = 5.6, vh: CGFloat = 10.5
            let lw = DotMatrix.width(label.count, height: lh), vw = DotMatrix.width(value.count, height: vh)
            _ = DotMatrix.draw(label, x: r.midX - lw / 2, centerY: r.minY + 9, height: lh, maxWidth: r.width - 4,
                               color: dim, glow: false)
            _ = DotMatrix.draw(value, x: r.midX - vw / 2, centerY: r.maxY - 11, height: vh, maxWidth: r.width - 4,
                               color: on, glow: true)
            return
        }
        let labelFont: NSFont = Rack.vintage ? .monospacedSystemFont(ofSize: 7.5, weight: .medium) : Rack.font(7.5, .bold)
        Rack.draw(label, in: NSRect(x: r.minX, y: r.minY + 4, width: r.width, height: 10),
                  Rack.attrs(labelFont, dim, align: .center, kern: 1.2))
        let valueFont: NSFont = Rack.vintage ? .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
                                             : Rack.mono(14, .semibold)
        Rack.draw(value, in: NSRect(x: r.minX, y: r.minY + 14, width: r.width, height: 18),
                  Rack.attrs(valueFont, on, glow: true, align: .center))
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onReset?(); return }
        knob?.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) { knob?.mouseDragged(with: event) }
    override func scrollWheel(with event: NSEvent) { knob?.scrollWheel(with: event) }
}

// MARK: - Effect module

final class EffectUnitView: NSView, NSDraggingSource {
    static let height: CGFloat = 68

    var index = 0 { didSet { needsDisplay = true } }
    var name = ""
    var screwSalt: UInt64 = 0
    var maker = ""
    var category = L("EFFECT")
    var accent: NSColor = Rack.grey { didSet { power.color = accent; updateMixTip(); needsDisplay = true } }
    var bypassed = false { didSet { power.isOn = !bypassed; needsDisplay = true } }
    var mix: CGFloat = 1 { didSet { mixKnob.value = mix; mixReadout.mix = mix; updateMixTip() } }

    let power = LEDButton()
    let mixKnob = KnobView()
    let mixReadout = MixReadout()
    var onMix: ((CGFloat) -> Void)?
    let editB = HWButton(L("Edit"))
    let upB = HWButton("↑")
    let downB = HWButton("↓")
    let removeB = HWButton("✕")
    var onBypass: ((Bool) -> Void)?
    var onEdit: (() -> Void)?
    var onUp: (() -> Void)?
    var onDown: (() -> Void)?
    var onRemove: (() -> Void)?
    /// Right-click → "Colour" submenu (per plugin, remembered).
    var colorMenu: (() -> NSMenu)?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let colorMenu else { return nil }
        let m = NSMenu(); m.autoenablesItems = false
        let item = NSMenuItem(title: L("Colour"), action: nil, keyEquivalent: "")
        item.submenu = colorMenu()
        m.addItem(item)
        return m
    }

    private var dragOrigin: NSPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [power, mixReadout, mixKnob, editB, upB, downB, removeB] as [NSView] { addSubview(v) }
        mixReadout.knob = mixKnob
        mixReadout.onReset = { [weak self] in
            guard let self else { return }
            self.mix = 1
            self.onMix?(1)
        }
        mixKnob.defaultValue = 1
        mixKnob.studioCap = .red
        mixKnob.value = 1
        mixKnob.onChange = { [weak self] v in
            guard let self else { return }
            self.mix = v
            self.onMix?(v)
        }
        updateMixTip()
        power.style = .toggle
        power.toolTip = L("Active / bypass")
        power.onToggle = { [weak self] on in self?.onBypass?(!on) }
        editB.onClick = { [weak self] in self?.onEdit?() }
        upB.onClick = { [weak self] in self?.onUp?() }
        downB.onClick = { [weak self] in self?.onDown?() }
        removeB.onClick = { [weak self] in self?.onRemove?() }
        removeB.accent = Rack.red
        toolTip = L("Drag the left edge to move · double-click to edit")
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateMixTip() {
        let pct = Int((mix * 100).rounded())
        let tip = pct >= 100 ? L("MIX 100 % — series (double-click to reset)")
                             : LF("MIX %ld %% — parallel, dry signal blended in", pct)
        mixKnob.toolTip = tip
        mixReadout.toolTip = tip
        mixKnob.color = accent          // keeps the effect colour, series (100 %) included
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let cy = bounds.height / 2
        let studio = Rack.vintage && !Rack.lexicon
        power.frame = studio ? NSRect(x: 84, y: cy - 15, width: 34, height: 36)
                             : (Rack.vintage ? NSRect(x: 84, y: cy - 11, width: 46, height: 22)
                                             : NSRect(x: 64, y: cy - 11, width: 40, height: 22))
        var x = bounds.width - (Rack.vintage ? 56 : 18)
        x -= 30; removeB.frame = NSRect(x: x, y: cy - 13, width: 30, height: 26)
        x -= 36; downB.frame = NSRect(x: x, y: cy - 13, width: 30, height: 26)
        x -= 34; upB.frame = NSRect(x: x, y: cy - 13, width: 30, height: 26)
        x -= 80; editB.frame = NSRect(x: x, y: cy - 13, width: 70, height: 26)
        x -= 52; mixKnob.frame = NSRect(x: x, y: cy - 21, width: 42, height: 42)
        x -= 54; mixReadout.frame = NSRect(x: x, y: cy - 17, width: 48, height: 34)
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: cardInset, dy: cardInset)
        let cy = bounds.height / 2
        Rack.screwSeed = screwSalt != 0 ? screwSalt : Rack.seed(name + "\(index)")   // follows the effect when moved
        Rack.drawCard(card)
        Rack.drawAccentEdge(card, color: bypassed ? accent.withAlphaComponent(0.3) : accent)

        // grip (dot grid) — on hardware themes the ear screws are enough
        if !Rack.vintage {
            for row in 0..<3 {
                for col in 0..<2 {
                    let dot = NSRect(x: 18 + CGFloat(col) * 5, y: cy - 7 + CGFloat(row) * 5, width: 2.2, height: 2.2)
                    Rack.textFaint.setFill()
                    NSBezierPath(ovalIn: dot).fill()
                }
            }
        }

        let studio = Rack.vintage && !Rack.lexicon
        if Rack.vintage {
            Rack.drawSection(NSRect(x: 44, y: studio ? 9 : 6, width: bounds.width - 88, height: bounds.height - (studio ? 14 : 12)),
                             title: studio ? (bypassed ? "BYPASS" : category) : nil)
        }

        // slot number
        Rack.draw(String(format: "%02d", index + 1), in: NSRect(x: Rack.vintage ? 56 : 34, y: cy - (studio ? 5 : 8), width: 26, height: 16),
                  Rack.vintage ? Rack.attrs(Rack.font(13, .semibold), Rack.text)
                               : Rack.attrs(Rack.mono(11, .semibold), Rack.textDim))

        // name + maker · category
        let tx: CGFloat = studio ? 138 : (Rack.vintage ? 150 : 122)
        let tw = max(60, mixReadout.frame.minX - tx - 12)
        var nameColor = bypassed ? Rack.textFaint : Rack.text
        var makerColor = Rack.textDim
        var catColor = bypassed ? Rack.red : accent
        if Rack.vintage {
            let strip = studio ? NSRect(x: tx - 8, y: cy - 15, width: tw + 8, height: 36)
                               : NSRect(x: tx - 8, y: cy - 20, width: tw + 8, height: 40)
            Rack.drawLCD(strip)
            let band = NSRect(x: strip.minX + 1, y: strip.minY + 1, width: 5, height: strip.height - 2)
            (bypassed ? accent.withAlphaComponent(0.35) : accent).setFill()
            band.fill()
            nameColor = bypassed ? Rack.displayTextDim.withAlphaComponent(0.6) : Rack.displayText
            makerColor = Rack.displayTextDim
            catColor = bypassed ? Rack.hex(0xFF4A3A) : accent
        }
        if studio {
            Rack.draw(name, in: NSRect(x: tx + 4, y: cy - 12, width: tw - 10, height: 19),
                      Rack.attrs(.systemFont(ofSize: 14.5, weight: .medium), nameColor, glow: !bypassed))
            Rack.draw(maker.uppercased(), in: NSRect(x: tx + 4, y: cy + 5, width: tw - 10, height: 13),
                      Rack.attrs(.monospacedSystemFont(ofSize: 9, weight: .regular), makerColor, kern: 0.6))
            return
        }
        if Rack.vintage {
            let x = tx + 4
            let maxW = tw - 10
            DotMatrix.draw(name, x: x, centerY: cy - 8, height: 14, maxWidth: maxW, color: nameColor, glow: !bypassed)
            var used = DotMatrix.draw(maker.uppercased() + " · ", x: x, centerY: cy + 11, height: 7.7, maxWidth: maxW * 0.6,
                                      color: makerColor, glow: false)
            used += DotMatrix.draw(bypassed ? "BYPASS" : category, x: x + used, centerY: cy + 11, height: 7.7,
                                   maxWidth: maxW - used, color: catColor, glow: !bypassed)
            return
        }
        Rack.draw(name, in: NSRect(x: tx, y: cy - 18, width: tw - 8, height: 21),
                  Rack.attrs(Rack.font(16, .semibold), nameColor))
        let sub = NSMutableAttributedString(string: maker.uppercased(),
                                            attributes: Rack.attrs(Rack.font(9.5, .bold), makerColor, kern: 1.2))
        sub.append(NSAttributedString(string: "   ·   ", attributes: Rack.attrs(Rack.font(9.5, .bold), makerColor)))
        sub.append(NSAttributedString(string: bypassed ? "BYPASS" : category,
                                      attributes: Rack.attrs(Rack.font(9.5, .bold), catColor, kern: 1.2)))
        sub.draw(in: NSRect(x: tx + (Rack.vintage ? 4 : 0), y: cy + 5, width: tw - 8, height: 14))
    }

    // Drag and drop — only from the grip on the left edge (dots + slot number; rack ear on hardware themes)
    private var gripRect: NSRect {
        NSRect(x: 0, y: 0, width: Rack.vintage ? 82 : 60, height: bounds.height)
    }

    override func resetCursorRects() {
        addCursorRect(gripRect, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onEdit?(); return }
        let p = convert(event.locationInWindow, from: nil)
        dragOrigin = gripRect.contains(p) ? event.locationInWindow : nil
        if dragOrigin != nil { NSCursor.closedHand.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let o = dragOrigin else { return }
        let p = event.locationInWindow
        guard hypot(p.x - o.x, p.y - o.y) > 4 else { return }
        dragOrigin = nil
        let item = NSPasteboardItem()
        item.setString(String(index), forType: .rackRow)
        let di = NSDraggingItem(pasteboardWriter: item)
        di.setDraggingFrame(bounds, contents: snapshot(of: self))
        _ = beginDraggingSession(with: [di], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) { dragOrigin = nil; window?.invalidateCursorRects(for: self) }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }
}

// MARK: - Empty “add effect” slot

/// Small indicator LED (no click): the limiter's "LIMIT" light.
final class IndicatorLED: NSView {
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }
    var color = Rack.red
    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 8
        let r = NSRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        NSGraphicsContext.saveGraphicsState()
        if isOn {
            let g = NSShadow(); g.shadowColor = color; g.shadowBlurRadius = 6; g.set()
        }
        (isOn ? color : Rack.darker(color, 0.7)).setFill()
        NSBezierPath(ovalIn: r).fill()
        NSGraphicsContext.restoreGraphicsState()
        Rack.hex(0x000000, 0.6).setStroke()
        NSBezierPath(ovalIn: r).stroke()
    }
}

/// End of the chain: "Add effect", then the make-up gain (0…+24 dB, after the last effect)
/// and the LIMIT light of the 0 dBFS output limiter.
final class AddPlateView: NSView {
    /// Hardware themes: as tall as the ARP / DRUMS modules, so the MAKE-UP knob sits inside the frame.
    static var height: CGFloat { Rack.vintage ? 68 : 60 }
    let addB = HWButton(L("＋  Add effect"), primary: true)
    var onAdd: (() -> Void)?
    let gainK = KnobView()
    let gainR = LCDReadout()
    let limitLED = IndicatorLED()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [addB, gainK, gainR, limitLED] as [NSView] { addSubview(v) }
        addB.onClick = { [weak self] in self?.onAdd?() }
        gainK.label = "MAKE-UP"
        gainK.defaultValue = 1.0 / 3      // 0 dB (range −12 … +24 dB)
        // 1 dB steps, ⇧ for anything in between
        gainK.snap = { v in ((v * 36 - 12).rounded() + 12) / 36 }
        gainK.glidesBetweenDetents = true
        gainK.studioCap = .red
        gainK.toolTip = L("Make-up gain after the last effect (−12 … +24 dB) · double-click = 0 dB")
        gainR.label = "GAIN"
        limitLED.toolTip = L("Output limiter (0 dBFS): lights when it is working")
        setGain(0)
    }

    func setGain(_ db: Float) {
        gainR.value = String(format: "%+.1f dB", db)
        gainR.bright = abs(db) > 0.05
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        addB.frame = NSRect(x: (bounds.width - 190) / 2, y: (bounds.height - 28) / 2, width: 190, height: 28)
        // right-hand end, before the ear: LIMIT · GAIN screen · MAKE-UP knob
        let right = bounds.width - (Rack.vintage ? 64 : 26)
        let cy = bounds.height / 2
        gainK.frame = NSRect(x: right - 56, y: cy - 27 + (Rack.vintage && !Rack.lexicon ? 3 : 0), width: 56, height: 54)
        gainR.frame = NSRect(x: gainK.frame.minX - 8 - 70, y: cy - 17, width: 70, height: 34)
        limitLED.frame = NSRect(x: gainR.frame.minX - 8 - 36, y: cy - 12, width: 36, height: 14)
        gainK.color = Rack.orange
    }

    override func draw(_ dirtyRect: NSRect) {
        defer {
            Rack.draw("LIMIT", in: NSRect(x: limitLED.frame.minX - 6, y: limitLED.frame.maxY + 1, width: 48, height: 10),
                      Rack.attrs(Rack.font(7.5, .bold), Rack.textDim, align: .center, kern: 0.8))
        }
        if Rack.vintage {           // blank panel
            Rack.screwSeed = Rack.seed("add")
            Rack.drawFaceplate(bounds.insetBy(dx: 1, dy: 1))
            let studio = !Rack.lexicon        // same frame as the ARP / DRUMS modules
            Rack.drawSection(NSRect(x: 44, y: studio ? 9 : 6, width: bounds.width - 88, height: bounds.height - (studio ? 14 : 12)))
            return
        }
        let r = bounds.insetBy(dx: 1.5, dy: 1.5)
        let p = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
        Rack.hex(0xFFFFFF, 0.02).setFill()
        p.fill()
        Rack.hex(0x5A4A3F).setStroke()
        p.lineWidth = 1.2
        let dash: [CGFloat] = [6, 5]
        p.setLineDash(dash, count: 2, phase: 0)
        p.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onAdd?() }
    }
}

// MARK: - The rack (rails + modules), scroll view document

final class RackStackView: NSView {
    let instrument = InstrumentUnitView()
    let arp = ArpUnitView()
    /// The ARP module unfolds under the instrument while the arpeggiator is on.
    var showsArp = false { didSet { if showsArp != oldValue { arp.isHidden = !showsArp; relayout() } } }
    let drums = DrumUnitView()
    var showsDrums = false { didSet { if showsDrums != oldValue { drums.isHidden = !showsDrums; relayout() } } }
    private(set) var effects: [EffectUnitView] = []
    let addPlate = AddPlateView()
    var onMove: ((Int, Int) -> Void)?
    private var dropIndex: Int?
    private let gap: CGFloat = 8
    private let railW: CGFloat = 14
    private let railX: CGFloat = 10
    private var cardX: CGFloat { Rack.vintage ? railX - 4 : 14 }   // hardware themes: ears cover the rails; modern: no rails

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(instrument)
        addSubview(arp)
        arp.isHidden = true
        addSubview(drums)
        drums.isHidden = true
        addSubview(addPlate)
        registerForDraggedTypes([.rackRow])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Bottom of the instrument (or of the ARP module when shown).
    var topOfEffects: CGFloat { showsDrums ? drums.frame.maxY : (showsArp ? arp.frame.maxY : instrument.frame.maxY) }

    func setEffects(_ views: [EffectUnitView]) {
        effects.forEach { $0.removeFromSuperview() }
        effects = views
        views.forEach { addSubview($0) }
        relayout()
    }

    /// Height the rack needs (all modules), reported when it changes: the window follows it.
    var onContentHeight: ((CGFloat) -> Void)?
    private(set) var lastContentHeight: CGFloat = 0

    func relayout() {
        let clip = enclosingScrollView?.contentView.bounds.size ?? bounds.size
        var frames: [(NSView, CGFloat)] = [(instrument as NSView, InstrumentUnitView.height)]
        if showsArp { frames.append((arp as NSView, ArpUnitView.height)) }
        if showsDrums { frames.append((drums as NSView, DrumUnitView.height)) }
        frames += effects.map { ($0 as NSView, EffectUnitView.height) }
        frames.append((addPlate as NSView, AddPlateView.height))
        let total = frames.reduce(CGFloat(28)) { $0 + $1.1 + gap }
        if abs(total - lastContentHeight) > 0.5 {
            lastContentHeight = total
            let cb = onContentHeight
            // before the window is on screen: size it right away (no visible resize at launch)
            if window?.isVisible != true { cb?(total) } else { DispatchQueue.main.async { cb?(total) } }
        }
        setFrameSize(NSSize(width: clip.width, height: max(total, clip.height)))
        var y: CGFloat = 14
        for (v, h) in frames {
            v.frame = NSRect(x: cardX, y: y, width: max(100, bounds.width - 2 * cardX), height: h)
            v.needsLayout = true
            y += h + gap
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Rack.background.setFill()
        bounds.fill()
        if !Rack.vintage {   // soft warm glow in the middle
            NSGradient(starting: Rack.hex(0x2A1C12, 0.55), ending: Rack.hex(0x15100D, 0))?
                .draw(in: bounds, relativeCenterPosition: NSPoint(x: 0, y: -0.6))
        }
        if Rack.vintage {
            // perforated black rack rails
            for x in [railX, bounds.width - railX - railW] {
                let rail = NSRect(x: x, y: 0, width: railW, height: bounds.height)
                NSGradient(colors: [Rack.hex(0x1E1F22), Rack.hex(0x3A3C40), Rack.hex(0x1E1F22)])?.draw(in: rail, angle: 0)
                var hy: CGFloat = 6
                while hy < bounds.height {
                    let hole = NSBezierPath(roundedRect: NSRect(x: rail.midX - 3.5, y: hy, width: 7, height: 7), xRadius: 1, yRadius: 1)
                    Rack.hex(0x08090A).setFill()
                    hole.fill()
                    hy += 15.5
                }
            }
        }
        // insertion line during drag and drop
        if let i = dropIndex {
            let y: CGFloat
            if i < effects.count { y = effects[i].frame.minY - gap / 2 }
            else { y = (effects.last?.frame.maxY ?? topOfEffects) + gap / 2 }
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = Rack.orange
            sh.shadowBlurRadius = 8
            sh.set()
            Rack.orange.setFill()
            NSBezierPath(roundedRect: NSRect(x: cardX + 20, y: y - 1.5, width: bounds.width - 2 * cardX - 40, height: 3),
                         xRadius: 1.5, yRadius: 1.5).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func insertionIndex(for p: NSPoint) -> Int {
        effects.filter { $0.frame.midY < p.y }.count
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let i = insertionIndex(for: convert(sender.draggingLocation, from: nil))
        if i != dropIndex { dropIndex = i; needsDisplay = true }
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropIndex = nil
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropIndex = nil; needsDisplay = true }
        guard let s = sender.draggingPasteboard.pasteboardItems?.first?.string(forType: .rackRow),
              let from = Int(s), var to = dropIndex else { return false }
        if from < to { to -= 1 }
        if from != to { onMove?(from, to) }
        return true
    }
}

// MARK: - Header

final class RackHeaderView: NSView {
    static var height: CGFloat { Rack.vintage ? 118 : 100 }
    let lcd = LCDView()
    let meter = MeterView()
    let knob = KnobView()
    let midiLED = LEDButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [lcd, meter, knob, midiLED] as [NSView] { addSubview(v) }
        knob.label = "MASTER"
        knob.retroStyle = .input           // like the PCM's INPUT knob beside the HEADROOM meter
        midiLED.style = .led
        midiLED.interactive = false
        midiLED.isOn = false
        midiLED.color = Rack.lexicon ? Rack.lexiconRed : Rack.amber
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let w = bounds.width
        let v = Rack.vintage
        let lx = Rack.lexicon
        midiLED.frame = NSRect(x: w - (v ? 92 : 62), y: lx ? 24 : (v ? 50 : 26), width: 24, height: 24)   // retro: LED + label above the blue band
        knob.frame = v ? NSRect(x: w - 172, y: 34, width: 66, height: 70)
                       : NSRect(x: w - 134, y: 12, width: 64, height: 78)
        meter.frame = v ? (lx ? NSRect(x: w - 238, y: 36, width: 50, height: 52) : NSRect(x: w - 214, y: 38, width: 26, height: 48))
                        : NSRect(x: w - 170, y: 16, width: 22, height: 66)
        // retro: the VFD characters are wider — the display gets the room up to the meter
        let lcdX: CGFloat = v ? (lx ? 226 : 238) : 206
        lcd.frame = v ? NSRect(x: lcdX, y: 30, width: max(200, meter.frame.minX - lcdX - (lx ? 18 : 32)), height: 60)
                      : NSRect(x: lcdX, y: 16, width: max(200, meter.frame.minX - lcdX - 22), height: 66)
    }

    override func draw(_ dirtyRect: NSRect) {
        Rack.background.setFill()
        bounds.fill()
        let card = NSRect(x: 10, y: 6, width: bounds.width - 20, height: bounds.height - 12)
        Rack.screwSeed = Rack.seed("header")
        Rack.drawCard(card, radius: 14, top: Rack.hex(0x3A2E25), bottom: Rack.hex(0x261E19))
        if Rack.lexicon {
            // Lexicon nod: the PCM's blue band, from the left of the display to the right of the
            // last control, lower half of the panel — here only a faint tint and a fine edge.
            let x0 = lcd.frame.minX - 18, x1 = midiLED.frame.maxX + 10
            let top = lcd.frame.midY + 6                     // lower half, as on the PCM
            let band = NSRect(x: x0, y: top, width: x1 - x0, height: card.maxY - 6 - top)
            // keep the LCD out of it (its glass edge must not pick up the tint); the meter sits on top of it
            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(rect: band)
            for d in [lcd.frame] {
                clip.append(NSBezierPath(roundedRect: d.insetBy(dx: -4, dy: -4), xRadius: 6, yRadius: 6))
            }
            clip.windingRule = .evenOdd
            clip.addClip()
            Rack.lexiconBlue.withAlphaComponent(0.16).setFill()
            band.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if Rack.vintage {
            let w = bounds.width
            let sh = bounds.height - 24
            Rack.drawSection(NSRect(x: 54, y: 12, width: lcd.frame.minX - 54 - 14, height: sh))
            Rack.drawSection(NSRect(x: meter.frame.minX - 16, y: 12, width: w - 54 - meter.frame.minX + 16, height: sh),
                             title: Rack.lexicon ? "Headroom · Output" : "Output")
            if Rack.lexicon {
                Rack.draw("AU RACK", in: NSRect(x: 58, y: 34, width: lcd.frame.minX - 76, height: 30),
                          Rack.attrs(Rack.modelLine(25), Rack.text))
                Rack.draw("DIGITAL EFFECTS HOST", in: NSRect(x: 60, y: 66, width: lcd.frame.minX - 76, height: 16),
                          Rack.attrs(Rack.modelLine(10), Rack.textDim, kern: 0.3))
                Rack.draw("DISPLAY", in: NSRect(x: lcd.frame.minX, y: lcd.frame.minY - 18, width: 120, height: 14),
                          Rack.attrs(Rack.font(9.5, .semibold), Rack.textDim, kern: 0.5))
            } else {
                Rack.draw("AU RACK", in: NSRect(x: 72, y: 36, width: lcd.frame.minX - 90, height: 30),
                          Rack.attrs(Rack.font(25, .semibold), Rack.text, kern: 1.2))
                let it = NSFont(name: "HelveticaNeue-Italic", size: 13) ?? Rack.font(13, .regular)   // like "Master Buss Processor"
                Rack.draw("Audio Unit Host", in: NSRect(x: 74, y: 66, width: lcd.frame.minX - 90, height: 18),
                          Rack.attrs(it, Rack.textDim))
            }
            Rack.draw("MIDI", in: NSRect(x: midiLED.frame.midX - 20, y: midiLED.frame.maxY + 2, width: 40, height: 14),
                      Rack.attrs(Rack.font(10, .semibold), Rack.text, align: .center))
            let lrX = meter.frame.minX + (Rack.lexicon ? 16 : 0)
            let lrW = meter.frame.width - (Rack.lexicon ? 16 : 0)
            Rack.draw("L", in: NSRect(x: lrX, y: meter.frame.maxY + 3, width: lrW / 2, height: 12),
                      Rack.attrs(Rack.font(8.5, .semibold), Rack.textDim, align: .center))
            Rack.draw("R", in: NSRect(x: lrX + lrW / 2, y: meter.frame.maxY + 3, width: lrW / 2, height: 12),
                      Rack.attrs(Rack.font(8.5, .semibold), Rack.textDim, align: .center))
            return
        }
        let lx: CGFloat = 32
        // copper line
        let line = NSBezierPath(roundedRect: NSRect(x: card.minX + 14, y: card.maxY - 2.5, width: card.width - 28, height: 1.5),
                                xRadius: 0.75, yRadius: 0.75)
        NSGradient(colors: [Rack.copper.withAlphaComponent(0), Rack.copper, Rack.orange, Rack.copper,
                            Rack.copper.withAlphaComponent(0)])?.draw(in: line, angle: 0)
        let dot = NSBezierPath(ovalIn: NSRect(x: lx, y: 34, width: 10, height: 10))
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = Rack.orange
        sh.shadowBlurRadius = 8
        sh.set()
        Rack.orange.setFill()
        dot.fill()
        NSGraphicsContext.restoreGraphicsState()
        Rack.draw("AU", in: NSRect(x: lx + 18, y: 22, width: 60, height: 34), Rack.attrs(Rack.font(30, .heavy), Rack.text))
        Rack.draw("Rack", in: NSRect(x: lx + 68, y: 25, width: 110, height: 32), Rack.attrs(Rack.font(27, .light), Rack.copper))
        Rack.draw("AUDIO UNIT HOST", in: NSRect(x: lx + 20, y: 62, width: 150, height: 12),
                  Rack.attrs(Rack.font(8.5, .bold), Rack.textDim, kern: 2.4))
        Rack.draw("MIDI", in: NSRect(x: bounds.width - 70, y: 54, width: 38, height: 12),
                  Rack.attrs(Rack.font(9, .bold), Rack.textDim, align: .center, kern: 1.5))
    }
}

// MARK: - Footer

final class RackFooterView: NSView, NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        L("Right-click: capture the last 2 minutes and what to keep (⌘K, or ⌃⌥⌘K from any app)")
    }

    static let height: CGFloat = 60
    let newB = HWButton(L("New"))
    let openB = HWButton(L("Open…"))
    let saveB = HWButton(L("Save…"))
    /// Master tempo: the tempo of everything (ARP, DRUMS and the plugins' own arps / synced delays),
    /// at the right end of the transport-like bottom bar.
    let tempoR = LCDReadout()
    var status = "" { didSet { needsDisplay = true } }
    var hint = "" { didSet { needsDisplay = true } }
    private var statusRect = NSRect.zero
    /// CAPTURE: the message display is the (invisible) button. Click = capture, right-click = options.
    var statusMenu: (() -> NSMenu)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        for v in [newB, openB, saveB, tempoR] as [NSView] { addSubview(v) }
        tempoR.label = "BPM"
        tempoR.menuOpensUpward = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        var x: CGFloat = Rack.vintage ? 58 : 26
        let y: CGFloat = 17
        newB.frame = NSRect(x: x, y: y, width: 82, height: 26); x += 88
        openB.frame = NSRect(x: x, y: y, width: 76, height: 26); x += 82
        saveB.frame = NSRect(x: x, y: y, width: 104, height: 26); x += 116
        let right = bounds.width - (Rack.vintage ? 58 : 26)
        tempoR.frame = NSRect(x: right - 64, y: 13, width: 64, height: 34)
        statusRect = NSRect(x: x, y: 12, width: max(120, tempoR.frame.minX - 10 - x), height: 36)
        removeAllToolTips()
        addToolTip(statusRect, owner: self, userData: nil)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard statusRect.contains(p) else { return super.mouseDown(with: event) }
        if event.modifierFlags.contains(.control) { return popStatusMenu(event) }
        // a click (to bring the window forward…) never captures: right-click opens the CAPTURE menu
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard statusRect.contains(p) else { return super.rightMouseDown(with: event) }
        popStatusMenu(event)
    }

    private func popStatusMenu(_ event: NSEvent) {
        guard let m = statusMenu?() else { return }
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        Rack.background.setFill()
        bounds.fill()
        let card = NSRect(x: 10, y: 4, width: bounds.width - 20, height: bounds.height - 10)
        Rack.screwSeed = Rack.seed("footer")
        Rack.drawCard(card, radius: 12, top: Rack.hex(0x2C231E), bottom: Rack.hex(0x221B17))
        Rack.drawLCD(statusRect, radius: 7)
        // Text is shrunk (down to ~75 %) rather than cut with "…": everything written stays readable.
        let tw = statusRect.width - 24
        func fit(_ s: String, _ size: CGFloat, _ make: (CGFloat) -> NSFont) -> NSFont {
            var sz = size
            while sz > size * 0.75, (s as NSString).size(withAttributes: [.font: make(sz)]).width > tw { sz -= 0.25 }
            return make(sz)
        }
        if Rack.vintage && !Rack.lexicon {
            Rack.draw(status, in: NSRect(x: statusRect.minX + 12, y: statusRect.minY + 3, width: tw, height: 16),
                      Rack.attrs(fit(status, 12) { .systemFont(ofSize: $0, weight: .medium) }, Rack.displayText, glow: true))
            Rack.draw(hint, in: NSRect(x: statusRect.minX + 12, y: statusRect.minY + 20, width: tw, height: 13),
                      Rack.attrs(fit(hint, 9) { .monospacedSystemFont(ofSize: $0, weight: .regular) }, Rack.displayTextDim))
            return
        }
        if Rack.vintage {
            let w = statusRect.width - 20
            func h(_ s: String, _ base: CGFloat) -> CGFloat {
                max(base * 0.75, min(base, w / max(CGFloat(s.count), 1) * 7 / 6))
            }
            DotMatrix.draw(status, x: statusRect.minX + 10, centerY: statusRect.minY + 11, height: h(status, 10.5),
                           maxWidth: w, color: Rack.displayText)
            DotMatrix.draw(hint, x: statusRect.minX + 10, centerY: statusRect.minY + 27, height: h(hint, 7),
                           maxWidth: w, color: Rack.displayTextDim, glow: false)
            return
        }
        Rack.draw(status, in: NSRect(x: statusRect.minX + 12, y: statusRect.minY + 4, width: tw, height: 15),
                  Rack.attrs(fit(status, 11.5) { Rack.font($0, .semibold) }, Rack.displayText, glow: true))
        Rack.draw(hint, in: NSRect(x: statusRect.minX + 12, y: statusRect.minY + 20, width: tw, height: 13),
                  Rack.attrs(fit(hint, 9.5) { Rack.mono($0, .medium) }, Rack.displayTextDim.withAlphaComponent(0.7)))
    }
}
