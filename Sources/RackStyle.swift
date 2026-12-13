import AppKit
import AudioToolbox

// MARK: - Themes

enum RackTheme: String {
    case modern      // espresso / copper / aluminium
    case vintage = "studio"   // studio: matte black faceplate, silkscreened frames, red knob, OLED-style displays
    case lexicon              // 90s multi-effect: black face, italic labels, tinted VFD, rubber buttons
}

/// Digital display colours (legacy, no longer exposed in the UI).
enum DisplayColor: String, CaseIterable {
    case cyan, blue, amber, green, red
    var title: String {
        switch self {
        case .cyan: return "Cyan VFD (PCM 80 style)"
        case .blue: return "Blue VFD"
        case .amber: return "Amber"
        case .green: return "Green"
        case .red: return "Red LED"
        }
    }
    var main: UInt32 {
        switch self {
        case .cyan: return 0x5EF2D6
        case .blue: return 0x62D2FF
        case .amber: return 0xFFB547
        case .green: return 0x7CF29A
        case .red: return 0xFF4D3D
        }
    }
    var dim: UInt32 {
        switch self {
        case .cyan: return 0x39A896
        case .blue: return 0x3A8DBE
        case .amber: return 0xC98A3A
        case .green: return 0x4AA866
        case .red: return 0xB8392E
        }
    }
}

// MARK: - Palette & drawing

enum Rack {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: a)
    }

    static var theme: RackTheme = RackTheme(rawValue: UserDefaults.standard.string(forKey: "ui.theme") ?? "") ?? .modern {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "ui.theme") }
    }
    /// True for the “hardware” themes (studio and retro): rack ears, screws, hardware displays.
    static var vintage: Bool { theme != .modern }
    static var lexicon: Bool { theme == .lexicon }

    static var displayColor: DisplayColor = DisplayColor(rawValue: UserDefaults.standard.string(forKey: "ui.display") ?? "") ?? .cyan {
        didSet { UserDefaults.standard.set(displayColor.rawValue, forKey: "ui.display") }
    }

    // Backgrounds
    static var background: NSColor { vintage ? hex(0x0A0A0B) : hex(0x15100D) }
    static var cardTop: NSColor { lexicon ? hex(0x222325) : (vintage ? hex(0x25262A) : hex(0x2C231E)) }
    static var cardBottom: NSColor { lexicon ? hex(0x141516) : (vintage ? hex(0x1A1B1E) : hex(0x221B17)) }
    static var cardBorder: NSColor { vintage ? hex(0x000000) : hex(0x3E3129) }
    /// Light grey silkscreen (section frames)
    static var silk: NSColor { hex(0xA2A5AA) }
    static var glass: NSColor { lexicon ? hex(0x03151A) : (vintage ? hex(0x050607) : hex(0x0D0907)) }   // displays
    // Displays: retro = blue VFD, studio = white (white/red contrast), modern = amber
    static var displayText: NSColor { lexicon ? hex(DisplayColor.blue.main) : (vintage ? hex(0xF4F3EF) : amber) }
    static var displayTextDim: NSColor { lexicon ? hex(DisplayColor.blue.dim) : (vintage ? hex(0x9C9EA2) : hex(0xC9A58A)) }
    // Text
    static var text: NSColor { lexicon ? hex(0xDCDCDC) : (vintage ? hex(0xF3F2EF) : hex(0xF4ECE4)) }
    static var textDim: NSColor { lexicon ? hex(0xA6A8AB) : (vintage ? hex(0xCDCED1) : hex(0x9C8D82)) }
    static var textFaint: NSColor { vintage ? hex(0x7A7E83) : hex(0x6A5D55) }
    // Accents
    static var orange: NSColor { lexicon ? displayText : (vintage ? hex(0xD8402F) : hex(0xFF7A1A)) }   // main accent
    static var amber: NSColor { vintage ? hex(0xFFC766) : hex(0xFFB054) }
    static var copper: NSColor { vintage ? hex(0xC9CCD0) : hex(0xC97B45) }
    static let red = hex(0xE5533D)
    static let green = hex(0x8FD16A)
    static let grey = hex(0xA89A90)
    // Metal
    static var metalLight: NSColor { vintage ? hex(0xF2F3F5) : hex(0xD8D0C6) }
    static var metalMid: NSColor { vintage ? hex(0xB4B8BE) : hex(0xA39A8F) }
    static var metalDark: NSColor { vintage ? hex(0x6A6F76) : hex(0x6B635B) }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        if vintage {
            // Both panels are silkscreened in upright Helvetica: Portico II (labels "Attack",
            // "Threshold", "CHANNEL A") and Lexicon PCM 80/81 (keys "Program Banks", "Store",
            // "HEADROOM", "ADJUST"). Lexicon keeps bold italic only for its model line
            // ("PCM 81 DIGITAL EFFECTS PROCESSOR") — see `modelLine`.
            let name: String
            if weight.rawValue >= NSFont.Weight.bold.rawValue { name = "HelveticaNeue-Bold" }
            else if weight.rawValue >= NSFont.Weight.semibold.rawValue { name = "HelveticaNeue-Medium" }
            else { name = "HelveticaNeue" }
            if let f = NSFont(name: name, size: size) { return f }
        }
        return .systemFont(ofSize: size, weight: weight)
    }

    /// Lexicon model line: Helvetica bold italic ("PCM 81  DIGITAL EFFECTS PROCESSOR").
    /// Light blue of the PCM 80/81 lower panel.
    static let lexiconBlue = hex(0x5D9FD6)
    /// Red of the PCM 80/81 LEDs (button LEDs and 0 dB headroom).
    static let lexiconRed = hex(0xE8303A)

    static func modelLine(_ size: CGFloat) -> NSFont {
        NSFont(name: "HelveticaNeue-BoldItalic", size: size) ?? .systemFont(ofSize: size, weight: .bold)
    }

    // Colour + label from the plugin's main category
    /// Colour by family, most specific first: a delay is "delay" (teal), not its parent "space".
    private static let accentTable: [(ids: [String], color: UInt32)] = [
        (["reverb"], 0x8DB6DB),
        (["delay"], 0x6CC4B0),
        (["compressor", "limiter", "gate", "transient", "deesser", "multiband", "dynamics"], 0x7B8CF7),
        (["saturation", "ampsim", "lofi"], 0xE5533D),
        (["phaser", "flanger", "chorus", "tremolo", "vibrato", "rotary", "ringmod", "modulation"], 0xC28DE0),
        (["eq", "filter"], 0xA9C96E),
        (["pitch", "vocoder", "vocal"], 0xF2C14E),
        (["stereo"], 0x7FD0D3),
        (["glitch", "granular", "creative", "multieffect"], 0xF08AB0),
        (["channelstrip", "mastering"], 0xD9A066),
        (["analyzer", "utility", "restoration"], 0xA89A90),
        (["space"], 0x8DB6DB),
    ]

    /// Palette offered in the module's right-click menu (same colours as the families).
    /// No orange: it belongs to the instrument, ARP and DRUMS.
    static let palette: [(name: String, color: UInt32)] = [
        ("Sky blue", 0x8DB6DB), ("Teal", 0x6CC4B0), ("Cyan", 0x7FD0D3), ("Green", 0xA9C96E),
        ("Yellow", 0xF2C14E), ("Ochre", 0xD9A066), ("Indigo", 0x7B8CF7), ("Red", 0xE5533D),
        ("Pink", 0xF08AB0), ("Purple", 0xC28DE0), ("Grey", 0xA89A90),
    ]

    /// Colour chosen by the user for one plugin (any session), by AU component.
    static func customColorKey(_ d: AudioComponentDescription) -> String {
        "\(d.componentType)-\(d.componentSubType)-\(d.componentManufacturer)"
    }
    static func customColor(_ d: AudioComponentDescription) -> UInt32? {
        let dict = UserDefaults.standard.dictionary(forKey: "pluginColors") as? [String: Int] ?? [:]
        return dict[customColorKey(d)].map { UInt32($0) }
    }
    static func setCustomColor(_ c: UInt32?, for d: AudioComponentDescription) {
        var dict = UserDefaults.standard.dictionary(forKey: "pluginColors") as? [String: Int] ?? [:]
        dict[customColorKey(d)] = c.map { Int($0) }
        UserDefaults.standard.set(dict, forKey: "pluginColors")
    }

    static func accent(for ids: Set<String>) -> (color: NSColor, label: String) {
        for entry in accentTable {
            if let id = entry.ids.first(where: { ids.contains($0) }) {
                return (hex(entry.color), PluginCategories.label(id).uppercased())
            }
        }
        return (grey, L("EFFECT"))
    }

    static func swatch(_ c: UInt32) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            hex(c).setFill()
            NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()
            return true
        }
    }

    static func lighter(_ c: NSColor, _ f: CGFloat = 0.35) -> NSColor { c.blended(withFraction: f, of: .white) ?? c }
    static func darker(_ c: NSColor, _ f: CGFloat = 0.5) -> NSColor { c.blended(withFraction: f, of: .black) ?? c }

    // All views are flipped: angle 90 = top to bottom.

    /// Modern card, or screwed hardware faceplate (studio / retro).
    static func drawCard(_ r: NSRect, radius: CGFloat = 10, top: NSColor? = nil, bottom: NSColor? = nil) {
        if vintage { drawFaceplate(r); return }
        let t = top ?? cardTop, b = bottom ?? cardBottom
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = hex(0x000000, 0.45)
        sh.shadowBlurRadius = 10
        sh.shadowOffset = NSSize(width: 0, height: -3)
        sh.set()
        b.setFill()
        p.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: t, ending: b)?.draw(in: p, angle: 90)
        cardBorder.setStroke()
        p.lineWidth = 1
        p.stroke()
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        hex(0xFFFFFF, 0.06).setStroke()
        let hl = NSBezierPath()
        hl.move(to: NSPoint(x: r.minX, y: r.minY + 1))
        hl.line(to: NSPoint(x: r.maxX, y: r.minY + 1))
        hl.lineWidth = 1
        hl.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Set by each module before drawing its faceplate: the screws of a module get their own,
    /// stable "random" turn (same module → same screws at every redraw, different from its neighbours).
    static var screwSeed: UInt64 = 0
    private static var screwTurn: CGFloat = 0
    static func seed(_ s: String) -> UInt64 {
        var h: UInt64 = 14_695_981_039_346_656_037            // FNV-1a
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return h
    }

    /// Matte black (bead-blasted) faceplate, rack ears with oval slots and screws.
    static func drawFaceplate(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = hex(0x000000, 0.8)
        sh.shadowBlurRadius = 8
        sh.shadowOffset = NSSize(width: 0, height: -3)
        sh.set()
        cardBottom.setFill()
        p.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: cardTop, ending: cardBottom)?.draw(in: p, angle: 90)
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        if lexicon {
            // retro: Lexicon PCM 80/81-style satin black paint — a very fine, even texture
            // (no bead blast) and a soft satin sheen across the panel
            // PCM 80/81: semi-matte (low-sheen satin) black, not gloss — a gloss panel would
            // also fight the blue display for attention
            satinColor.setFill()
            r.fill()
            NSGradient(colors: [hex(0xFFFFFF, 0), hex(0xFFFFFF, 0.025), hex(0xFFFFFF, 0)],
                       atLocations: [0, 0.45, 1], colorSpace: .deviceRGB)?.draw(in: r, angle: 80)
        } else {
            // studio: Portico II-style bead-blasted black aluminium — precomputed grain
            grainColor.setFill()
            r.fill()
        }
        // soft top highlight + edge
        NSGradient(starting: hex(0xFFFFFF, 0.05), ending: hex(0xFFFFFF, 0))?
            .draw(in: NSRect(x: r.minX, y: r.minY, width: r.width, height: min(30, r.height * 0.4)), angle: 90)
        hex(0xFFFFFF, 0.13).setStroke()
        let hl = NSBezierPath()
        hl.move(to: NSPoint(x: r.minX + 1, y: r.minY + 0.8))
        hl.line(to: NSPoint(x: r.maxX - 1, y: r.minY + 0.8))
        hl.lineWidth = 1
        hl.stroke()
        NSGraphicsContext.restoreGraphicsState()
        hex(0x000000).setStroke()
        p.lineWidth = 1
        p.stroke()
        // rack ears: oval slots, each with a screw in it
        let ys: [CGFloat] = r.height > 90 ? [r.minY + 20, r.maxY - 20] : [r.midY]
        var k: UInt64 = 0
        for y in ys {
            for (x, dx) in [(r.minX + 21, CGFloat(-1.5)), (r.maxX - 21, CGFloat(1.5))] {
                drawSlot(NSPoint(x: x, y: y))
                // own turn for every screw: module × position × theme (studio and retro never match)
                let themeSalt: UInt64 = lexicon ? 0x5DEE_CE66_D1CE_4E5B : 0x2545_F491_4F6C_DD1D
                var h = (screwSeed ^ themeSalt) &+ (k &+ 1) &* 0x9E37_79B9_7F4A_7C15
                h = (h ^ (h >> 33)) &* 0xFF51_AFD7_ED55_8CCD
                h = (h ^ (h >> 31)) &* 0xBF58_476D_1CE4_E5B9; h ^= h >> 29
                screwTurn = CGFloat(h % 360) * .pi / 180
                drawScrew(NSPoint(x: x + dx, y: y), r: 9)
                k += 1
            }
        }
    }

    /// 128×128 grain pattern generated once.
    private static let grainColor: NSColor = {
        let size = 128
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        var seed: UInt32 = 987_654
        for _ in 0..<(size * size / 6) {
            seed = seed &* 1_103_515_245 &+ 12_345
            let x = CGFloat((seed >> 8) % UInt32(size))
            seed = seed &* 1_103_515_245 &+ 12_345
            let y = CGFloat((seed >> 8) % UInt32(size))
            let light = (seed >> 3) % 2 == 0
            hex(light ? 0xFFFFFF : 0x000000, light ? 0.04 : 0.14).setFill()
            NSRect(x: x, y: y, width: 1, height: 1).fill()
        }
        img.unlockFocus()
        return NSColor(patternImage: img)
    }()

    /// Bead-blast grain for knob caps: very fine, light and dark specks.
    static let capGrain: NSColor = {
        let size = 64
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        var seed: UInt32 = 135_791
        for _ in 0..<(size * size / 3) {
            seed = seed &* 1_103_515_245 &+ 12_345
            let x = CGFloat((seed >> 8) % UInt32(size))
            seed = seed &* 1_103_515_245 &+ 12_345
            let y = CGFloat((seed >> 8) % UInt32(size))
            let light = (seed >> 3) % 2 == 0
            hex(light ? 0xFFFFFF : 0x000000, light ? 0.07 : 0.12).setFill()
            NSRect(x: x, y: y, width: 0.5, height: 0.5).fill()
        }
        img.unlockFocus()
        return NSColor(patternImage: img)
    }()

    /// Satin paint: dense, very low-contrast speckle (reads as a smooth, slightly soft surface).
    private static let satinColor: NSColor = {
        let size = 128
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        var seed: UInt32 = 246_813
        for _ in 0..<(size * size / 2) {
            seed = seed &* 1_103_515_245 &+ 12_345
            let x = CGFloat((seed >> 8) % UInt32(size))
            seed = seed &* 1_103_515_245 &+ 12_345
            let y = CGFloat((seed >> 8) % UInt32(size))
            let light = (seed >> 3) % 2 == 0
            hex(light ? 0xFFFFFF : 0x000000, light ? 0.012 : 0.035).setFill()
            NSRect(x: x, y: y, width: 1, height: 1).fill()
        }
        img.unlockFocus()
        return NSColor(patternImage: img)
    }()

    /// Oval rack-ear slot.
    static func drawSlot(_ c: NSPoint) {
        let rect = NSRect(x: c.x - 12, y: c.y - 5.5, width: 24, height: 11)
        let p = NSBezierPath(roundedRect: rect, xRadius: 5.5, yRadius: 5.5)
        hex(0x030303).setFill()
        p.fill()
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        NSGradient(starting: hex(0x000000, 0.9), ending: hex(0x000000, 0))?
            .draw(in: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 4), angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        hex(0xFFFFFF, 0.14).setStroke()
        let edge = NSBezierPath(roundedRect: rect.offsetBy(dx: 0, dy: 0.8), xRadius: 5.5, yRadius: 5.5)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: rect.minX - 1, y: rect.midY + 1, width: rect.width + 2, height: rect.height)).addClip()
        edge.lineWidth = 0.8
        edge.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Silkscreened section frame with a centred title.
    static func drawSection(_ r: NSRect, title: String? = nil) {
        if lexicon {
            if let title {
                draw(title.uppercased(), in: NSRect(x: r.minX + 4, y: r.minY + 2, width: r.width - 8, height: 16),
                     attrs(font(11, .semibold), text, kern: 0.4))
            }
            return
        }
        let p = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        silk.withAlphaComponent(0.85).setStroke()
        p.lineWidth = 1.3
        guard let title, !title.isEmpty else { p.stroke(); return }
        // title sits on the top line, which is interrupted behind it
        let a = attrs(font(10.5, .semibold), text, align: .center, kern: 0.8)
        let t = title.uppercased()
        let tw = (t as NSString).size(withAttributes: a).width + 14
        let notch = NSRect(x: r.midX - tw / 2, y: r.minY - 8, width: tw, height: 16)
        NSGraphicsContext.saveGraphicsState()
        let clip = NSBezierPath(rect: r.insetBy(dx: -4, dy: -10))
        clip.append(NSBezierPath(rect: notch))
        clip.windingRule = .evenOdd
        clip.addClip()
        p.stroke()
        NSGraphicsContext.restoreGraphicsState()
        draw(t, in: NSRect(x: notch.minX, y: r.minY - 7.5, width: notch.width, height: 15), a)
    }

    /// Accent band (modern theme only).
    static func drawAccentEdge(_ r: NSRect, color: NSColor, radius: CGFloat = 10, width: CGFloat = 4) {
        guard !vintage else { return }
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        color.setFill()
        NSRect(x: r.minX, y: r.minY, width: width, height: r.height).fill()
        NSGradient(starting: color.withAlphaComponent(0.16), ending: color.withAlphaComponent(0))?
            .draw(in: NSRect(x: r.minX + width, y: r.minY, width: 90, height: r.height), angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Smoked-glass screen (modern) or recessed hardware display (studio / retro).
    static func drawLCD(_ r: NSRect, radius: CGFloat = 8) {
        if vintage {
            // recessed display: bezel, black glass, inner shadow, reflection
            let bezel = NSBezierPath(roundedRect: r.insetBy(dx: lexicon ? -3 : -1, dy: lexicon ? -3 : -1),
                                     xRadius: lexicon ? 2 : 4, yRadius: lexicon ? 2 : 4)
            if lexicon {
                NSGradient(starting: hex(0x55585D), ending: hex(0x2C2E31))?.draw(in: bezel, angle: 90)
                hex(0x000000).setStroke()
                bezel.lineWidth = 1
                bezel.stroke()
            } else {
                // studio: flat, even frame — any top/bottom gradient on a long thin screen reads
                // as perspective (a lozenge one way or the other)
                hex(0x0A0B0C).setFill()
                bezel.fill()
            }
            let p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            glass.setFill()
            p.fill()
            NSGraphicsContext.saveGraphicsState()
            p.addClip()
            if lexicon {
                NSGradient(starting: hex(0x000000, 0.9), ending: hex(0x000000, 0))?
                    .draw(in: NSRect(x: r.minX, y: r.minY, width: r.width, height: 7), angle: 90)
            } else {
                // even recess all around
                hex(0x000000, 0.55).setStroke()
                p.lineWidth = 3
                p.stroke()
            }
            if lexicon {
                NSGradient(starting: displayText.withAlphaComponent(0.06), ending: displayText.withAlphaComponent(0))?
                    .draw(in: r, relativeCenterPosition: .zero)
            } else {
                displayText.withAlphaComponent(0.025).setFill()      // studio: even glass tint, no gradient
                r.fill()
            }
            if lexicon {   // subtle pixel grid (VFD)
                hex(0xFFFFFF, 0.025).setFill()
                var yy = r.minY + 1
                while yy < r.maxY {
                    NSRect(x: r.minX, y: yy, width: r.width, height: 0.5).fill()
                    yy += 2
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        glass.setFill()
        p.fill()
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        NSGradient(starting: hex(0xFF7A1A, 0.07), ending: hex(0xFF7A1A, 0))?.draw(in: r, angle: 90)
        NSGradient(starting: hex(0xFFFFFF, 0.05), ending: hex(0xFFFFFF, 0))?
            .draw(in: NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.45), angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        hex(0x000000, 0.9).setStroke()
        p.lineWidth = 1
        p.stroke()
        hex(0xFFFFFF, 0.05).setStroke()
        let b = NSBezierPath()
        b.move(to: NSPoint(x: r.minX + radius, y: r.maxY + 0.5))
        b.line(to: NSPoint(x: r.maxX - radius, y: r.maxY + 0.5))
        b.stroke()
    }

    /// Rack screw of the hardware themes: aluminium cup washer and domed black-oxide steel head
    /// (same colours as before), M6 scale (Ø 12 mm on a 44.45 mm unit → Ø ≈ 18 pt on a 68 pt module),
    /// Phillips recess, each screw turned at its own angle.
    static func drawPhillipsScrew(_ c: NSPoint, r: CGFloat) {
        let rect = NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        let ring = NSBezierPath(ovalIn: rect)
        // contact shadow on the ear
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = hex(0x000000, 0.7)
        sh.shadowBlurRadius = 2
        sh.shadowOffset = NSSize(width: 0, height: -1)
        sh.set()
        metalDark.setFill()
        ring.fill()
        NSGraphicsContext.restoreGraphicsState()
        // aluminium washer: thin and matte, so the head stays the subject
        NSGradient(starting: darker(metalLight, 0.45), ending: darker(metalDark, 0.4))?.draw(in: ring, angle: 70)
        hex(0x000000, 0.45).setStroke()
        ring.lineWidth = 0.5
        ring.stroke()

        // domed black head
        let hr = r * 0.88
        let headRect = NSRect(x: c.x - hr, y: c.y - hr, width: 2 * hr, height: 2 * hr)
        let head = NSBezierPath(ovalIn: headRect)
        NSGraphicsContext.saveGraphicsState()
        let hs = NSShadow()
        hs.shadowColor = hex(0x000000, 0.6)
        hs.shadowBlurRadius = 1.2
        hs.shadowOffset = NSSize(width: 0.4, height: -0.8)
        hs.set()
        hex(0x0A0A0B).setFill()
        head.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [hex(0x55585D), hex(0x1C1D20), hex(0x0A0A0B)])?
            .draw(in: head, relativeCenterPosition: NSPoint(x: -0.35, y: -0.4))
        // treated steel (black oxide): fine grain and a faint cold sheen
        NSGraphicsContext.saveGraphicsState()
        head.addClip()
        NSGraphicsContext.current?.cgContext.setAlpha(0.35)
        grainColor.setFill()
        headRect.fill()
        NSGraphicsContext.current?.cgContext.setAlpha(1)
        NSGradient(starting: hex(0x9FB0C8, 0.16), ending: hex(0x9FB0C8, 0))?
            .draw(in: NSRect(x: headRect.minX, y: headRect.minY, width: headRect.width, height: headRect.height * 0.55), angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        hex(0xFFFFFF, 0.10).setStroke()
        let bevel = NSBezierPath(ovalIn: headRect.insetBy(dx: 0.6, dy: 0.6))
        bevel.lineWidth = 0.5
        bevel.stroke()

        // Phillips recess: four tapered wings and a conical centre, at a per-screw angle
        let angle = screwTurn
        func cross(_ o: NSPoint) -> NSBezierPath {
            let path = NSBezierPath()
            let len = hr * 0.66, wIn = hr * 0.18, wOut = hr * 0.11
            for k in 0..<4 {
                let a = angle + CGFloat(k) * .pi / 2
                let ux = cos(a), uy = sin(a), px = -uy, py = ux
                let pts = [NSPoint(x: o.x + px * wIn, y: o.y + py * wIn),
                           NSPoint(x: o.x + ux * len + px * wOut, y: o.y + uy * len + py * wOut),
                           NSPoint(x: o.x + ux * len - px * wOut, y: o.y + uy * len - py * wOut),
                           NSPoint(x: o.x - px * wIn, y: o.y - py * wIn)]
                path.move(to: pts[0]); for q in pts.dropFirst() { path.line(to: q) }; path.close()
            }
            path.windingRule = .nonZero
            return path
        }
        func cone(_ o: NSPoint) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: o.x - hr * 0.27, y: o.y - hr * 0.27, width: hr * 0.54, height: hr * 0.54))
        }
        // lit lower-right wall of the recess, then the recess itself
        hex(0xFFFFFF, 0.22).setFill()
        let lit = NSPoint(x: c.x + 0.6, y: c.y + 0.6)
        cross(lit).fill(); cone(lit).fill()
        hex(0x000000).setFill()
        cross(c).fill(); cone(c).fill()
        // specular glint on the dome
        let glint = NSBezierPath(ovalIn: NSRect(x: c.x - hr * 0.6, y: c.y - hr * 0.72, width: hr * 0.45, height: hr * 0.24))
        hex(0xFFFFFF, 0.22).setFill()
        glint.fill()
    }

    /// Screw: discreet hex head (modern) or black Phillips head on an aluminium washer (studio / retro).
    static func drawScrew(_ c: NSPoint, r: CGFloat = 4.5) {
        let rect = NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        let p = NSBezierPath(ovalIn: rect)
        if vintage { drawPhillipsScrew(c, r: r); return }
        NSGradient(starting: metalLight, ending: metalDark)?.draw(in: p, angle: 70)
        hex(0x000000, 0.6).setStroke()
        p.lineWidth = 0.8
        p.stroke()
        let hexPath = NSBezierPath()
        for i in 0..<6 {
            let t = (CGFloat(i) * 60 + 30) * .pi / 180
            let pt = NSPoint(x: c.x + r * 0.5 * cos(t), y: c.y + r * 0.5 * sin(t))
            if i == 0 { hexPath.move(to: pt) } else { hexPath.line(to: pt) }
        }
        hexPath.close()
        hex(0x2A231E).setFill()
        hexPath.fill()
    }

    /// “Jewel” indicator lamp (faceted coloured glass).
    static func drawJewel(_ c: NSPoint, r: CGFloat, color: NSColor, lit: Bool) {
        let bezel = NSBezierPath(ovalIn: NSRect(x: c.x - r - 2, y: c.y - r - 2, width: 2 * r + 4, height: 2 * r + 4))
        if vintage {
            NSGradient(starting: hex(0x000000), ending: hex(0x4A4D52))?.draw(in: bezel, angle: 90)
        } else {
            NSGradient(starting: metalLight, ending: metalDark)?.draw(in: bezel, angle: 90)
        }
        let glassP = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        if lit {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = color
            sh.shadowBlurRadius = 8
            sh.set()
            color.setFill()
            glassP.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(colors: [lighter(color, 0.6), color, darker(color, 0.25)])?
                .draw(in: glassP, relativeCenterPosition: NSPoint(x: -0.3, y: -0.3))
        } else {
            NSGradient(colors: [darker(color, 0.45), darker(color, 0.75)])?
                .draw(in: glassP, relativeCenterPosition: NSPoint(x: -0.3, y: -0.3))
        }
        hex(0x000000, 0.5).setStroke()
        glassP.lineWidth = 0.8
        glassP.stroke()
    }

    static func attrs(_ font: NSFont, _ color: NSColor, glow: Bool = false, engraved: Bool = false,
                      align: NSTextAlignment = .left, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle()
        ps.lineBreakMode = .byTruncatingTail
        ps.alignment = align
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: ps]
        if kern != 0 { a[.kern] = kern }
        if glow {
            let sh = NSShadow()
            sh.shadowColor = color.withAlphaComponent(0.55)
            sh.shadowBlurRadius = 8
            sh.shadowOffset = .zero
            a[.shadow] = sh
        } else if engraved || (vintage && color == text) {
            let sh = NSShadow()
            sh.shadowColor = hex(0x000000, vintage ? 0.45 : 0.6)
            sh.shadowBlurRadius = 0
            sh.shadowOffset = NSSize(width: 0, height: -1)
            a[.shadow] = sh
        }
        return a
    }

    static func draw(_ s: String, in r: NSRect, _ a: [NSAttributedString.Key: Any]) {
        (s as NSString).draw(in: r, withAttributes: a)
    }
}

// MARK: - Button

final class HWButton: NSView {
    var title: String { didSet { needsDisplay = true } }
    var accent: NSColor?
    var primary = false { didSet { needsDisplay = true } }
    /// Hardware themes: draw the small "on" LED inside the button (off when an LED sits next to it).
    var showsLED = true { didSet { needsDisplay = true } }
    var isEnabled = true { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    private var pressed = false
    private var hovering = false
    private var tracking: NSTrackingArea?

    init(_ title: String, accent: NSColor? = nil, primary: Bool = false) {
        self.title = title
        self.accent = accent
        self.primary = primary
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        Rack.vintage ? drawVintage() : drawModern()
    }

    private func drawModern() {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = min(7, r.height / 2)
        let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        let titleColor: NSColor
        if primary && isEnabled {
            let top = pressed ? Rack.hex(0xD9600E) : (hovering ? Rack.hex(0xFF9445) : Rack.hex(0xFF8A2E))
            let bottom = pressed ? Rack.hex(0xC2540B) : Rack.hex(0xE8650F)
            NSGradient(starting: top, ending: bottom)?.draw(in: p, angle: 90)
            Rack.hex(0x000000, 0.4).setStroke()
            titleColor = Rack.hex(0x1C120B)
        } else {
            let base = pressed ? Rack.hex(0x2A211C) : (hovering && isEnabled ? Rack.hex(0x4A3C33) : Rack.hex(0x3A2F28))
            NSGradient(starting: Rack.lighter(base, 0.04), ending: base)?.draw(in: p, angle: 90)
            Rack.hex(0x56463B).setStroke()
            titleColor = !isEnabled ? Rack.textFaint : (accent ?? Rack.text)
        }
        p.lineWidth = 1
        p.stroke()
        let a = Rack.attrs(Rack.font(10.5, .semibold), titleColor, align: .center, kern: 0.6)
        Rack.draw(title, in: NSRect(x: 2, y: (bounds.height - 14) / 2 + (pressed ? 0.5 : 0), width: bounds.width - 4, height: 14), a)
    }

    /// Studio button: black push button, grey outline, LED for the main action.
    /// Retro button: grey rubber, red LED for the main action.
    private func drawRubber() {
        let r = bounds.insetBy(dx: 1.5, dy: 1.5)
        let p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = Rack.hex(0x000000, pressed ? 0.4 : 0.85)
        sh.shadowBlurRadius = pressed ? 1 : 2.5
        sh.shadowOffset = NSSize(width: 0, height: pressed ? -0.5 : -1.5)
        sh.set()
        Rack.hex(0x3A3D42).setFill()
        p.fill()
        NSGraphicsContext.restoreGraphicsState()
        let top = pressed ? Rack.hex(0x3E4146) : (hovering && isEnabled ? Rack.hex(0x787C82) : Rack.hex(0x65686E))
        NSGradient(starting: top, ending: pressed ? Rack.hex(0x4A4D52) : Rack.hex(0x45484D))?.draw(in: p, angle: 90)
        Rack.hex(0x000000, 0.8).setStroke()
        p.lineWidth = 1
        p.stroke()
        var titleColor: NSColor = !isEnabled ? Rack.hex(0x8A8D92) : (accent ?? Rack.hex(0xF2F2F2))
        var textX: CGFloat = 2
        if primary && isEnabled && !showsLED { titleColor = Rack.hex(0xFFFFFF) }
        if primary && isEnabled && showsLED {
            let led = NSRect(x: r.minX + 7, y: r.midY - 2.5, width: 5, height: 5)
            NSGraphicsContext.saveGraphicsState()
            let g = NSShadow()
            g.shadowColor = Rack.hex(0xFF3B30)
            g.shadowBlurRadius = 5
            g.set()
            Rack.hex(0xFF3B30).setFill()
            NSBezierPath(ovalIn: led).fill()
            NSGraphicsContext.restoreGraphicsState()
            textX = 10
            titleColor = Rack.hex(0xFFFFFF)
        }
        Rack.draw(title.uppercased(), in: NSRect(x: textX, y: (bounds.height - 14) / 2 + (pressed ? 0.5 : 0),
                                                 width: bounds.width - textX - 2, height: 15),
                  Rack.attrs(Rack.font(10, .semibold), titleColor, align: .center, kern: 0.3))
    }

    private func drawVintage() {
        if Rack.lexicon { drawRubber(); return }
        let r = bounds.insetBy(dx: 1, dy: 1)
        let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = Rack.hex(0x000000, pressed ? 0.3 : 0.8)
        sh.shadowBlurRadius = pressed ? 1 : 3
        sh.shadowOffset = NSSize(width: 0, height: pressed ? -0.5 : -1.5)
        sh.set()
        Rack.hex(0x111214).setFill()
        p.fill()
        NSGraphicsContext.restoreGraphicsState()
        let top = pressed ? Rack.hex(0x0C0C0E) : (hovering && isEnabled ? Rack.hex(0x2C2E32) : Rack.hex(0x222327))
        NSGradient(starting: top, ending: Rack.hex(0x0E0F11))?.draw(in: p, angle: 90)
        Rack.silk.withAlphaComponent(hovering && isEnabled ? 0.9 : 0.55).setStroke()
        p.lineWidth = 1
        p.stroke()
        var titleColor: NSColor = !isEnabled ? Rack.textFaint : (accent ?? Rack.text)
        var textX: CGFloat = 2
        if primary && isEnabled && !showsLED { titleColor = Rack.orange }
        if primary && isEnabled && showsLED {
            titleColor = Rack.text
            textX = 14                                   // keep the title clear of the LED
            let led = NSRect(x: r.minX + 7, y: r.midY - 3, width: 6, height: 6)
            NSGraphicsContext.saveGraphicsState()
            let g = NSShadow()
            g.shadowColor = Rack.orange
            g.shadowBlurRadius = 6
            g.set()
            Rack.orange.setFill()
            NSBezierPath(ovalIn: led).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let a = Rack.attrs(Rack.font(11, .semibold), titleColor, align: .center, kern: 0.5)
        Rack.draw(title.uppercased(), in: NSRect(x: textX, y: (bounds.height - 15) / 2 + (pressed ? 0.5 : 0),
                                                 width: bounds.width - textX - 2, height: 16), a)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        display()
        var inside = true
        while let e = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            inside = bounds.contains(convert(e.locationInWindow, from: nil))
            if pressed != inside { pressed = inside; display() }
            if e.type == .leftMouseUp { break }
        }
        pressed = false
        needsDisplay = true
        if inside { onClick?() }
    }
}

// MARK: - Toggle switch (.toggle style) or indicator (.led style)

final class LEDButton: NSView {
    enum Style { case toggle, led }
    var style: Style = .toggle { didSet { needsDisplay = true } }
    var isOn = true { didSet { needsDisplay = true } }
    var color: NSColor = Rack.orange { didSet { needsDisplay = true } }
    var interactive = true
    var onToggle: ((Bool) -> Void)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        switch style {
        case .toggle: Rack.vintage ? drawInButton() : drawToggle()
        case .led:
            if Rack.lexicon {
                drawFlatLED(NSPoint(x: bounds.midX, y: bounds.midY), r: min(bounds.width, bounds.height) * 0.22, color: color)
            } else if Rack.vintage {
                let d = min(bounds.width, bounds.height)
                Rack.drawJewel(NSPoint(x: bounds.midX, y: bounds.midY), r: d * 0.3, color: color, lit: isOn)
            } else {
                drawLED()
            }
        }
    }

    private func drawToggle() {
        let h: CGFloat = min(bounds.height, 20)
        let w: CGFloat = min(bounds.width, 36)
        let track = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        let p = NSBezierPath(roundedRect: track, xRadius: h / 2, yRadius: h / 2)
        if isOn {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = color.withAlphaComponent(0.6)
            sh.shadowBlurRadius = 7
            sh.set()
            color.setFill()
            p.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: Rack.hex(0xFFFFFF, 0.25), ending: Rack.hex(0xFFFFFF, 0))?.draw(in: p, angle: 90)
        } else {
            Rack.hex(0x1A1411).setFill()
            p.fill()
        }
        Rack.hex(0x000000, 0.5).setStroke()
        p.lineWidth = 1
        p.stroke()
        let kd = h - 4
        let kx = isOn ? track.maxX - kd - 2 : track.minX + 2
        let knob = NSBezierPath(ovalIn: NSRect(x: kx, y: track.minY + 2, width: kd, height: kd))
        NSGraphicsContext.saveGraphicsState()
        let ks = NSShadow()
        ks.shadowColor = Rack.hex(0x000000, 0.5)
        ks.shadowBlurRadius = 2
        ks.shadowOffset = NSSize(width: 0, height: -1)
        ks.set()
        NSGradient(starting: Rack.metalLight, ending: Rack.metalMid)?.draw(in: knob, angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        Rack.hex(0x000000, 0.35).setStroke()
        knob.lineWidth = 0.8
        knob.stroke()
    }

    /// Studio “IN”: round glass lamp in the category colour + silkscreened label.
    /// Flat 5 mm LED, 90s front-panel style.
    private func drawFlatLED(_ c: NSPoint, r: CGFloat, color: NSColor) {
        let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r - 1.5, y: c.y - r - 1.5, width: 2 * r + 3, height: 2 * r + 3))
        Rack.hex(0x050505).setFill()
        ring.fill()
        let p = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        if isOn {
            NSGraphicsContext.saveGraphicsState()
            let g = NSShadow()
            g.shadowColor = color
            g.shadowBlurRadius = 7
            g.set()
            color.setFill()
            p.fill()
            NSGraphicsContext.restoreGraphicsState()
            Rack.hex(0xFFFFFF, 0.55).setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - r * 0.45, y: c.y - r * 0.6, width: r * 0.6, height: r * 0.45)).fill()
        } else {
            Rack.darker(color, 0.75).setFill()
            p.fill()
        }
    }

    private func drawInButton() {
        if Rack.lexicon {
            let rr: CGFloat = 4.5
            let c = NSPoint(x: bounds.minX + rr + 6, y: bounds.midY)
            drawFlatLED(c, r: rr, color: color)
            Rack.draw("IN", in: NSRect(x: c.x + rr + 6, y: bounds.midY - 8, width: bounds.width - (c.x + rr + 6), height: 16),
                      Rack.attrs(Rack.font(11, .semibold), isOn ? Rack.text : Rack.textFaint))
            return
        }
        if bounds.height >= 30 {   // studio: lamp above, label below (like the reference faceplate)
            let rr: CGFloat = 6.5
            let c = NSPoint(x: bounds.midX, y: bounds.minY + rr + 3)
            Rack.drawJewel(c, r: rr, color: color, lit: isOn)
            Rack.draw("IN", in: NSRect(x: 0, y: c.y + rr + 4, width: bounds.width, height: 14),
                      Rack.attrs(Rack.font(10.5, .semibold), isOn ? Rack.text : Rack.textFaint, align: .center))
            return
        }
        let rr = min(bounds.height * 0.32, 7.5)
        let c = NSPoint(x: bounds.minX + rr + 4, y: bounds.midY)
        Rack.drawJewel(c, r: rr, color: color, lit: isOn)
        Rack.draw("IN", in: NSRect(x: c.x + rr + 5, y: bounds.midY - 8, width: bounds.width - (c.x + rr + 5), height: 16),
                  Rack.attrs(Rack.font(11, .semibold), isOn ? Rack.text : Rack.textFaint))
    }

    private func drawLED() {
        let d = min(bounds.width, bounds.height) * 0.55
        let r = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        let p = NSBezierPath(ovalIn: r)
        if isOn {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = color
            sh.shadowBlurRadius = 9
            sh.set()
            color.setFill()
            p.fill()
            NSGraphicsContext.restoreGraphicsState()
        } else {
            Rack.darker(color, 0.78).setFill()
            p.fill()
        }
        Rack.hex(0x000000, 0.6).setStroke()
        p.lineWidth = 1
        p.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard interactive else { return }
        isOn.toggle()
        onToggle?(isOn)
    }
}

// MARK: - Knob

final class KnobView: NSView {
    var value: CGFloat = 0.8 { didSet { value = min(max(value, 0), 1); needsDisplay = true } }
    var defaultValue: CGFloat = 0.8
    var color: NSColor = Rack.orange { didSet { needsDisplay = true } }
    var label = ""
    var onChange: ((CGFloat) -> Void)?
    /// A suggested position (MAKE-UP advice): a small LED on the scale, dimmed once the knob is on it.
    var suggested: CGFloat? { didSet { if suggested != oldValue { needsDisplay = true } } }
    /// The suggestion lies beyond the knob's range (shown at the end stop): it never goes out.
    var suggestedBeyond = false { didSet { if suggestedBeyond != oldValue { needsDisplay = true } } }
    /// ⌥-click (MAKE-UP: apply the advice).
    var onOptionClick: (() -> Void)?
    private var lastY: CGFloat = 0

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ c: NSPoint, _ deg: CGFloat, _ r: CGFloat) -> NSPoint {
        let t = deg * .pi / 180
        return NSPoint(x: c.x + r * cos(t), y: c.y + r * sin(t))
    }

    private func arc(_ c: NSPoint, _ r: CGFloat, from a0: CGFloat, to a1: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let steps = max(2, Int(abs(a1 - a0) / 4))
        for i in 0...steps {
            let pt = point(c, a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps), r)
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.lineCapStyle = .round
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        let labelH: CGFloat = label.isEmpty ? 0 : 14
        let size = min(bounds.width, bounds.height - labelH)
        let c = NSPoint(x: bounds.midX, y: size / 2)
        let r = size / 2 - 5
        let angle = 135 + 270 * value
        if Rack.vintage {
            drawVintage(c, r, angle)
        } else {
            drawModern(c, r, angle)
        }
        if let s = suggested {
            let on = !suggestedBeyond && abs(s - value) < 0.5 / 36                      // within ½ dB on MAKE-UP's 36 dB
            drawAdviceLED(point(c, 135 + 270 * min(max(s, 0), 1), r + 1.5), on: on)
        }
        if !label.isEmpty {
            Rack.draw(label, in: NSRect(x: 0, y: bounds.height - labelH, width: bounds.width, height: labelH),
                      Rack.attrs(Rack.font(9, .bold), Rack.textDim, align: .center, kern: 1.5))
        }
    }

    /// The MAKE-UP advice as a tiny indicator in the theme's own style and accent colour: lit while
    /// the knob is away from the advice, dimmed once it is on it. A glowing LED (Modern), a jewel
    /// lamp (Studio), a flat 90s front-panel LED (Retro).
    private func drawAdviceLED(_ pt: NSPoint, on: Bool) {
        let lit = !on
        let color = lit ? Rack.orange : Rack.darker(Rack.orange, 0.78)
        if Rack.vintage && !Rack.lexicon {
            Rack.drawJewel(pt, r: 1.9, color: Rack.orange, lit: lit)
            return
        }
        let r: CGFloat = Rack.lexicon ? 2.3 : 2.4
        let p = NSBezierPath(ovalIn: NSRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r))
        if Rack.lexicon {
            Rack.hex(0x050505).setFill()
            NSBezierPath(ovalIn: NSRect(x: pt.x - r - 1, y: pt.y - r - 1, width: 2 * r + 2, height: 2 * r + 2)).fill()
        }
        NSGraphicsContext.saveGraphicsState()
        if lit { let g = NSShadow(); g.shadowColor = Rack.orange; g.shadowBlurRadius = Rack.lexicon ? 5 : 6; g.set() }
        color.setFill(); p.fill()
        NSGraphicsContext.restoreGraphicsState()
        if !Rack.lexicon {
            if lit {
                Rack.hex(0xFFFFFF, 0.5).setFill()                    // glint
                NSBezierPath(ovalIn: NSRect(x: pt.x - r * 0.5, y: pt.y - r * 0.6, width: r * 0.6, height: r * 0.5)).fill()
            }
            Rack.hex(0x000000, 0.55).setStroke()
            p.lineWidth = 0.8
            p.stroke()
        }
    }

    private func drawModern(_ c: NSPoint, _ r: CGFloat, _ angle: CGFloat) {
        let track = arc(c, r, from: 135, to: 405)
        track.lineWidth = 3
        Rack.hex(0x0D0907).setStroke()
        track.stroke()
        if value > 0.001 {
            let v = arc(c, r, from: 135, to: angle)
            v.lineWidth = 3
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = color.withAlphaComponent(0.7)
            sh.shadowBlurRadius = 6
            sh.set()
            color.setStroke()
            v.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        let capR = r - 7
        let capRect = NSRect(x: c.x - capR, y: c.y - capR, width: 2 * capR, height: 2 * capR)
        let cap = NSBezierPath(ovalIn: capRect)
        NSGraphicsContext.saveGraphicsState()
        let cs = NSShadow()
        cs.shadowColor = Rack.hex(0x000000, 0.6)
        cs.shadowBlurRadius = 6
        cs.shadowOffset = NSSize(width: 0, height: -3)
        cs.set()
        Rack.metalMid.setFill()
        cap.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [Rack.metalLight, Rack.metalMid, Rack.metalDark])?.draw(in: cap, angle: 90)
        let top = NSBezierPath(ovalIn: capRect.insetBy(dx: capR * 0.18, dy: capR * 0.18))
        NSGradient(starting: Rack.hex(0xE6DED4), ending: Rack.hex(0xA0978C))?.draw(in: top, angle: 90)
        Rack.hex(0x000000, 0.45).setStroke()
        cap.lineWidth = 1
        cap.stroke()
        let ind = NSBezierPath()
        ind.move(to: point(c, angle, capR * 0.35))
        ind.line(to: point(c, angle, capR * 0.88))
        ind.lineWidth = 2.5
        ind.lineCapStyle = .round
        Rack.hex(0x2A1A10).setStroke()
        ind.stroke()
    }

    /// Studio knob: solid coloured cap, ribbed skirt, white pointer, numbered scale.
    /// Retro knob: large ribbed black knob, white marker, dotted scale.
    /// Retro (Lexicon PCM 80/81) knob: flat top with rounded edges, a groove every 45° on the
    /// side, white line from the centre. `.input` (MASTER) only draws a slightly thicker line.
    enum RetroStyle { case encoder, input }
    var retroStyle: RetroStyle = .encoder { didSet { needsDisplay = true } }

    /// Hard black plastic knob, Lexicon style: dot scale 0–10, knurled side, satin top.
    private func drawBlackKnob(_ c: NSPoint, _ r: CGFloat, _ angle: CGFloat) {
        // printed dot scale (white dots, as around the PCM's INPUT knob)
        for i in 0...10 {
            let pt = point(c, 135 + 27 * CGFloat(i), r + 1)
            Rack.hex(0xF0F0F0, 0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: pt.x - 1.2, y: pt.y - 1.2, width: 2.4, height: 2.4)).fill()
        }
        for (i, lbl) in [(0, "0"), (10, "10")] {
            let pt = point(c, 135 + 27 * CGFloat(i), r + 8)
            Rack.draw(lbl, in: NSRect(x: pt.x - 8, y: pt.y - 5, width: 16, height: 10),
                      Rack.attrs(Rack.font(7.5, .bold), Rack.text, align: .center))
        }
        let kr = r - 4
        // smooth cylinder seen slightly from above (side shows below / right of the top),
        // with a shallow groove every 45° on the side
        let side = NSPoint(x: c.x + 0.8, y: c.y + 1.8)
        let sil = NSBezierPath(ovalIn: NSRect(x: side.x - kr, y: side.y - kr, width: 2 * kr, height: 2 * kr))
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = Rack.hex(0x000000, 0.9)
        sh.shadowBlurRadius = 5
        sh.shadowOffset = NSSize(width: 1.2, height: -3)
        sh.set()
        Rack.hex(0x0B0B0C).setFill()
        sil.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [Rack.hex(0x2A2C30), Rack.hex(0x0E0F10)])?.draw(in: sil, angle: 60)
        NSGraphicsContext.saveGraphicsState()
        sil.addClip()
        for k in 0..<8 {
            let a = 22.5 + CGFloat(k) * 45
            let g = NSBezierPath()
            g.move(to: point(side, a, kr * 0.84))
            g.line(to: point(side, a, kr + 1))
            g.lineWidth = 1.2
            Rack.hex(0x000000, 0.75).setStroke()
            g.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        // top: flat hard plastic with a rounded edge — the edge roll catches the light top-left
        // and falls into shadow bottom-right, the flat face stays even
        let rim = NSBezierPath(ovalIn: NSRect(x: c.x - kr, y: c.y - kr, width: 2 * kr, height: 2 * kr))
        NSGradient(colors: [Rack.hex(0x55585D), Rack.hex(0x202226), Rack.hex(0x0B0B0C)],
                   atLocations: [0, 0.5, 1], colorSpace: .deviceRGB)?.draw(in: rim, angle: 45)
        let topR = kr * 0.91                       // tight edge radius
        let topRect = NSRect(x: c.x - topR, y: c.y - topR, width: 2 * topR, height: 2 * topR)
        let top = NSBezierPath(ovalIn: topRect)
        NSGradient(colors: [Rack.hex(0x232528), Rack.hex(0x1B1C1F)])?.draw(in: top, angle: 45)
        // soft transition between the flat face and the rounded edge
        Rack.hex(0x000000, 0.35).setStroke()
        top.lineWidth = 0.7
        top.stroke()
        Rack.hex(0x000000, 0.8).setStroke()
        rim.lineWidth = 0.7
        rim.stroke()

        // white position line, from the centre to the edge of the flat face
        let ind = NSBezierPath()
        ind.move(to: c)
        ind.line(to: point(c, angle, topR - 1))
        ind.lineWidth = retroStyle == .input ? 2 : 1.8
        ind.lineCapStyle = .round
        Rack.hex(0xF2F2F2).setStroke()
        ind.stroke()
    }

    /// Studio cap colours, as on the Portico II: red (main controls: Threshold, Ratio),
    /// white (Gain, Blend, Texture), dark slate (Attack, Release, Depth).
    enum StudioCap { case red, white, slate }
    var studioCap: StudioCap = .red { didSet { needsDisplay = true } }

    /// Portico II knob: smooth cylindrical cap with a flat matte top (no ribs), a short white
    /// pointer line, sitting in a silkscreened "ladder" scale (two arcs joined by rungs).
    private func drawVintage(_ c: NSPoint, _ r: CGFloat, _ angle: CGFloat) {
        if Rack.lexicon { drawBlackKnob(c, r, angle); return }
        let silk = Rack.hex(0xE9EAEC, 0.9)
        // ladder scale, 0 → 10 over 270°
        let r1 = r - 2.6, r2 = r + 0.8
        for rad in [r1, r2] {
            let a = arc(c, rad, from: 135, to: 405)
            a.lineWidth = 0.8
            silk.setStroke()
            a.stroke()
        }
        for i in 0...10 {
            let a = 135 + 27 * CGFloat(i)
            let t = NSBezierPath()
            t.move(to: point(c, a, r1))
            t.line(to: point(c, a, i == 0 || i == 10 || i == 5 ? r2 + 2.2 : r2))
            t.lineWidth = 0.8
            silk.setStroke()
            t.stroke()
        }
        for (i, lbl) in [(0, "0"), (10, "10")] {
            let a = 135 + 27 * CGFloat(i)
            let pt = point(c, a, r + 7)
            Rack.draw(lbl, in: NSRect(x: pt.x - 8, y: pt.y - 5, width: 16, height: 10),
                      Rack.attrs(Rack.font(7.5, .medium), Rack.textDim, align: .center))
        }

        let cap: NSColor, pointer: NSColor
        switch studioCap {
        case .red:   cap = Rack.hex(0xA8272B); pointer = Rack.hex(0xF4F4F2)
        case .white: cap = Rack.hex(0xE4E4E0); pointer = Rack.hex(0x1C1D20)
        case .slate: cap = Rack.hex(0x2D323C); pointer = Rack.hex(0xF4F4F2)
        }
        let kr = r - 5.5
        let face = NSRect(x: c.x - kr, y: c.y - kr, width: 2 * kr, height: 2 * kr)
        // cylinder skirt: seen slightly from above, it shows as a darker crescent bottom-right
        let skirt = NSBezierPath(ovalIn: face.offsetBy(dx: 0.9, dy: 1.8))
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = Rack.hex(0x000000, 0.75)
        sh.shadowBlurRadius = 4
        sh.shadowOffset = NSSize(width: 1.2, height: -2.5)
        sh.set()
        Rack.darker(cap, 0.55).setFill()
        skirt.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [Rack.darker(cap, 0.35), Rack.darker(cap, 0.6)])?.draw(in: skirt, angle: 45)
        // flat matte top
        let top = NSBezierPath(ovalIn: face)
        NSGradient(colors: [Rack.lighter(cap, 0.10), cap, Rack.darker(cap, 0.12)])?.draw(in: top, angle: -60)
        // bead-blasted anodised aluminium: fine matte grain on the cap
        NSGraphicsContext.saveGraphicsState()
        top.addClip()
        NSGraphicsContext.current?.cgContext.setAlpha(studioCap == .white ? 0.55 : 0.8)
        Rack.capGrain.setFill()
        face.fill()
        NSGraphicsContext.restoreGraphicsState()
        // soft machined edge: light top-left, dark bottom-right
        let hi = arc(c, kr - 0.6, from: 190, to: 300)
        hi.lineWidth = 1
        Rack.hex(0xFFFFFF, studioCap == .white ? 0.6 : 0.22).setStroke()
        hi.stroke()
        Rack.hex(0x000000, 0.35).setStroke()
        top.lineWidth = 0.6
        top.stroke()
        // pointer: a short straight line from mid-radius to the edge
        let ind = NSBezierPath()
        ind.move(to: point(c, angle, kr * 0.42))
        ind.line(to: point(c, angle, kr - 1.2))
        ind.lineWidth = 2.2
        ind.lineCapStyle = .round
        pointer.setStroke()
        ind.stroke()
    }

    /// Detents: maps the raw knob position to the nearest allowed value (e.g. musical notes).
    /// Holding ⇧ (fine adjustment) turns the detents off; a value left between two detents
    /// stays put on a normal drag until the knob reaches the next detent.
    var snap: ((CGFloat) -> CGFloat)?
    private var raw: CGFloat = 0           // un-snapped position while turning
    private var lastOutput: CGFloat = -1

    private func turn(by delta: CGFloat, fine: Bool) {
        if value != lastOutput { raw = value }          // value changed from outside: start from it
        raw = min(max(raw + delta, 0), 1)
        var v = raw
        if let snap, !fine {
            let target = snap(raw)
            let current = self.target ?? value          // while gliding: where the knob is heading
            if abs(snap(current) - current) > 0.0001 {  // left between two detents by a fine adjustment:
                let ahead = delta > 0 ? target > current : target < current
                v = ahead ? target : current            // hold until the next detent is reached
            } else {
                v = target
            }
        }
        if heavy {
            glide(to: v)
        } else {
            if v != value { value = v; onChange?(value) }
            lastOutput = value
        }
    }

    // Studio: Portico-style "heavy", damped rotation — the knob (and the sound) follows the hand
    // with a short critically-damped lag instead of jumping, and needs a little more travel.
    private var heavy: Bool { Rack.vintage && !Rack.lexicon && (snap == nil || glidesBetweenDetents) }
    /// Detents that are fine steps of a continuous value (make-up gain in dB): the damped
    /// rotation stays on. Off for musical detents (notes, gate values), which must land exactly.
    var glidesBetweenDetents = false
    private var target: CGFloat?
    private var glideTimer: Timer?

    private func glide(to v: CGFloat) {
        target = v
        guard glideTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.glideStep() }
        RunLoop.main.add(t, forMode: .common)
        glideTimer = t
    }

    private func glideStep() {
        guard let t = target else { stopGlide(); return }
        let d = t - value
        if abs(d) < 0.0006 { value = t; target = nil } else { value += d * 0.11 }   // ≈ 75 ms time constant: viscous
        lastOutput = value
        onChange?(value)
        if target == nil { stopGlide() }
    }

    private func stopGlide() { glideTimer?.invalidate(); glideTimer = nil }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let apply = onOptionClick { apply(); return }
        if event.clickCount == 2 {
            target = nil; stopGlide()
            value = defaultValue; lastOutput = value; raw = value; onChange?(value); return
        }
        lastY = event.locationInWindow.y
        raw = target ?? value
        lastOutput = value
    }

    override func mouseDragged(with event: NSEvent) {
        let dy = event.locationInWindow.y - lastY
        lastY = event.locationInWindow.y
        let fine = event.modifierFlags.contains(.shift)
        let k: CGFloat = heavy ? 0.5 : 1                 // heavier knob: twice the travel
        turn(by: dy * (fine ? 0.001 : 0.005) * k, fine: fine)
    }

    override func scrollWheel(with event: NSEvent) {
        let fine = event.modifierFlags.contains(.shift)
        // macOS turns ⇧ + mouse wheel into horizontal scrolling
        let d = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : (fine ? event.scrollingDeltaX : 0)
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 0.002 : (snap == nil || fine ? 0.02 : 0.045)
        turn(by: d * step * (fine ? 0.25 : 1) * (heavy ? 0.6 : 1), fine: fine)
    }
}

// MARK: - Meters: bars (modern), LED ladders (studio) or HEADROOM bars (retro)

final class MeterView: NSView {
    private var levels: (CGFloat, CGFloat) = (0, 0)
    private var holds: (CGFloat, CGFloat) = (0, 0)
    private var vu: (CGFloat, CGFloat) = (0, 0)       // needle position 0…1 (unused)

    override var isFlipped: Bool { true }

    private static func dbfs(_ amp: Float) -> Double {
        amp > 0.000_01 ? 20 * log10(Double(amp)) : -120
    }

    func update(_ l: Float, _ r: Float) {
        let nl = CGFloat(min(max((MeterView.dbfs(l) + 24) / 24, 0), 1))   // all three meters: −24 dB … 0 dBFS
        let nr = CGFloat(min(max((MeterView.dbfs(r) + 24) / 24, 0), 1))
        // instant rise, linear fall of 60 dB/s (2 dB per frame at 30 fps): back to the floor between
        // two kicks; the old proportional fall slowed down near the bottom and never got there
        let fall: CGFloat = 2.0 / 24
        levels = (max(nl, levels.0 - fall), max(nr, levels.1 - fall))
        holds = (max(levels.0, holds.0 - 0.04), max(levels.1, holds.1 - 0.04))   // peak marker: ~30 dB/s
        // VU: 0 VU ≈ -14 dBFS peak, -20 → +3 VU scale, ~300 ms ballistics
        func vuPos(_ a: Float) -> CGFloat {
            let v = MeterView.dbfs(a) + 14
            return CGFloat(min(max((v + 20) / 23, 0), 1.04))
        }
        vu = (vu.0 + (vuPos(l) - vu.0) * 0.22, vu.1 + (vuPos(r) - vu.1) * 0.22)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if Rack.vintage { drawVU() } else { drawBars() }
    }

    private func drawBars() {
        let barW: CGFloat = 6
        let gap: CGFloat = 4
        let h = bounds.height
        let x0 = (bounds.width - (barW * 2 + gap)) / 2
        for (ch, level) in [levels.0, levels.1].enumerated() {
            let x = x0 + CGFloat(ch) * (barW + gap)
            let trackRect = NSRect(x: x, y: 0, width: barW, height: h)
            let track = NSBezierPath(roundedRect: trackRect, xRadius: barW / 2, yRadius: barW / 2)
            Rack.glass.setFill()
            track.fill()
            if level > 0.005 {
                let lh = h * level
                NSGraphicsContext.saveGraphicsState()
                track.addClip()
                NSBezierPath(rect: NSRect(x: x, y: h - lh, width: barW, height: lh)).addClip()
                NSGradient(colors: [Rack.red, Rack.orange, Rack.amber], atLocations: [0, 0.25, 1],
                           colorSpace: .sRGB)?.draw(in: trackRect, angle: 90)
                NSGraphicsContext.restoreGraphicsState()
            }
            let hold = ch == 0 ? holds.0 : holds.1
            if hold > 0.01 {
                Rack.text.withAlphaComponent(0.85).setFill()
                NSRect(x: x, y: max(0, h - h * hold - 1), width: barW, height: 2).fill()
            }
        }
    }

    /// Vertical LED ladders (green → yellow → red), like a processor front panel.
    /// Retro HEADROOM: thick rectangular LED bars.
    /// Lexicon PCM 80/81 HEADROOM ladder: 5 rows (0 dB red, 6 yellow, 12 / 18 / 24 green),
    /// each row a pair of flat rectangular LEDs (L | R). Unlit lenses are opaque, tinted dark.
    private func drawHeadroom() {
        let rows: [(mark: String, db: Double, color: NSColor)] = [
            ("0", -0.5, Rack.lexiconRed), ("6", -6, Rack.hex(0xF2DC3C)),
            ("12", -12, Rack.hex(0x2FC48C)), ("18", -18, Rack.hex(0x2FC48C)), ("24", -24, Rack.hex(0x2FC48C)),
        ]
        let labelW: CGFloat = 16
        let colW = (bounds.width - labelW - 3) / 2
        let rowH = bounds.height / CGFloat(rows.count)
        let ledH = min(rowH * 0.56, 7)
        for (k, row) in rows.enumerated() {
            let cy = CGFloat(k) * rowH + rowH / 2
            Rack.draw(row.mark, in: NSRect(x: 0, y: cy - 5, width: labelW - 3, height: 10),
                      Rack.attrs(Rack.font(7, .bold), Rack.text, align: .right))
            for (ch, level) in [levels.0, levels.1].enumerated() {
                let db = Double(level) * 24 - 24
                // level 0 means "−24 dB or quieter": the 24 row must stay dark in silence
                let lit = level > 0.001 && db >= row.db
                let seg = NSRect(x: labelW + CGFloat(ch) * (colW + 3), y: cy - ledH / 2, width: colW, height: ledH)
                // a real component: black plastic bezel standing on the panel (the paint stops at it)
                let bezel = NSBezierPath(roundedRect: seg.insetBy(dx: -1.6, dy: -1.6), xRadius: 1.5, yRadius: 1.5)
                NSGraphicsContext.saveGraphicsState()
                let sh = NSShadow()
                sh.shadowColor = Rack.hex(0x000000, 0.8)
                sh.shadowBlurRadius = 1.5
                sh.shadowOffset = NSSize(width: 0, height: -0.8)
                sh.set()
                Rack.hex(0x0A0A0B).setFill()
                bezel.fill()
                NSGraphicsContext.restoreGraphicsState()
                if lit {
                    NSGraphicsContext.saveGraphicsState()
                    let g = NSShadow()
                    g.shadowColor = row.color
                    g.shadowBlurRadius = 5
                    g.set()
                    row.color.setFill()
                    seg.fill()
                    NSGraphicsContext.restoreGraphicsState()
                } else {
                    // unlit diffused lens: opaque, its own colour, slightly domed
                    NSGradient(colors: [Rack.darker(row.color, 0.5), Rack.darker(row.color, 0.7)])?.draw(in: seg, angle: 90)
                }
                // lens highlight (top edge)
                Rack.hex(0xFFFFFF, lit ? 0.35 : 0.14).setFill()
                NSRect(x: seg.minX + 1, y: seg.minY + 0.6, width: seg.width - 2, height: 0.9).fill()
            }
        }
    }

    private func drawVU() {
        if Rack.lexicon { drawHeadroom(); return }
        let n = 20
        let colW: CGFloat = 5
        let gap: CGFloat = 7
        let x0 = (bounds.width - (2 * colW + gap)) / 2
        let segH = bounds.height / CGFloat(n)
        for (ch, level) in [levels.0, levels.1].enumerated() {
            let x = x0 + CGFloat(ch) * (colW + gap)
            let lit = Int((level * CGFloat(n)).rounded())
            let hold = Int((ch == 0 ? holds.0 : holds.1) * CGFloat(n))
            for i in 0..<n {
                let y = bounds.maxY - CGFloat(i + 1) * segH
                let base: NSColor = i >= n - 3 ? Rack.hex(0xFF3B30) : (i >= n - 7 ? Rack.hex(0xFFD23C) : Rack.hex(0x52E06A))
                let on = i < lit || i == hold - 1
                let seg = NSRect(x: x, y: y + 0.6, width: colW, height: segH - 1.2)
                if on {
                    NSGraphicsContext.saveGraphicsState()
                    let g = NSShadow()
                    g.shadowColor = base
                    g.shadowBlurRadius = 5
                    g.set()
                    base.setFill()
                    seg.fill()
                    NSGraphicsContext.restoreGraphicsState()
                } else {
                    base.withAlphaComponent(0.13).setFill()
                    seg.fill()
                }
            }
        }
    }
}

// MARK: - Clickable display

final class LCDView: NSView {
    var lines: [String] = [] { didSet { needsDisplay = true } }
    var onClick: ((LCDView) -> Void)?
    private var hovering = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        Rack.drawLCD(bounds.insetBy(dx: 1, dy: 1))
        if hovering {
            Rack.orange.withAlphaComponent(0.45).setStroke()
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: Rack.vintage ? 2 : 8, yRadius: Rack.vintage ? 2 : 8)
            p.lineWidth = 1.2
            p.stroke()
        }
        if Rack.vintage && !Rack.lexicon {
            // Studio OLED: smooth text, crisp white, monospaced figures
            let specs: [(CGFloat, NSFont, NSColor)] = [
                (8, .systemFont(ofSize: 14, weight: .medium), Rack.displayText),
                (28, .monospacedSystemFont(ofSize: 10.5, weight: .regular), Rack.displayTextDim),
                (43, .monospacedSystemFont(ofSize: 10.5, weight: .regular), Rack.displayTextDim)]
            for (i, line) in lines.prefix(3).enumerated() {
                Rack.draw(line, in: NSRect(x: 14, y: specs[i].0, width: bounds.width - 28, height: 18),
                          Rack.attrs(specs[i].1, specs[i].2, glow: i == 0))
            }
            return
        }
        if Rack.vintage {
            let centers: [CGFloat] = [17, 35, 50]
            for (i, line) in lines.prefix(3).enumerated() {
                DotMatrix.draw(line, x: 14, centerY: centers[i], height: i == 0 ? 13 : 9.1, maxWidth: bounds.width - 28,
                               color: i == 0 ? Rack.displayText : Rack.displayTextDim, glow: i == 0)
            }
            return
        }
        var y: CGFloat = 9
        for (i, line) in lines.enumerated() {
            let f = i == 0 ? Rack.font(13.5, .semibold) : Rack.mono(10.5, .medium)
            let color = i == 0 ? Rack.displayText : Rack.displayTextDim.withAlphaComponent(i == 1 ? 0.9 : 0.7)
            Rack.draw(line, in: NSRect(x: 14, y: y, width: bounds.width - 28, height: 18),
                      Rack.attrs(f, color, glow: i == 0))
            y += i == 0 ? 20 : 16
        }
    }

    override func resetCursorRects() {
        if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func mouseDown(with event: NSEvent) { onClick?(self) }
}

// MARK: - Mini keyboard

final class MiniKeyboardView: NSView {
    var lowNote = 36
    var octaves = 4
    var active = [Bool](repeating: false, count: 128) { didSet { if active != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let color = Rack.orange
        let whiteOffsets = [0, 2, 4, 5, 7, 9, 11]
        let blackAfter = [0: 1, 1: 3, 3: 6, 4: 8, 5: 10]
        let whites = octaves * 7 + 1
        let frame = NSBezierPath(roundedRect: bounds, xRadius: Rack.vintage ? 3 : 6, yRadius: Rack.vintage ? 3 : 6)
        (Rack.vintage ? Rack.hex(0x1A1B1D) : Rack.glass).setFill()
        frame.fill()
        let r = bounds.insetBy(dx: 4, dy: 4)
        let w = r.width / CGFloat(whites)
        for i in 0..<whites {
            let note = lowNote + (i / 7) * 12 + whiteOffsets[i % 7]
            let k = NSRect(x: r.minX + CGFloat(i) * w + 0.75, y: r.minY, width: w - 1.5, height: r.height)
            let p = NSBezierPath(roundedRect: k, xRadius: 3, yRadius: 3)
            if note < 128 && active[note] {
                NSGraphicsContext.saveGraphicsState()
                let sh = NSShadow()
                sh.shadowColor = color.withAlphaComponent(0.7)
                sh.shadowBlurRadius = 6
                sh.set()
                color.setFill()
                p.fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                NSGradient(starting: Rack.hex(0xEFE8E0), ending: Rack.hex(0xCFC6BB))?.draw(in: p, angle: 90)
            }
        }
        for i in 0..<(whites - 1) {
            guard let semis = blackAfter[i % 7] else { continue }
            let note = lowNote + (i / 7) * 12 + semis
            let bw = w * 0.6
            let k = NSRect(x: r.minX + CGFloat(i + 1) * w - bw / 2, y: r.minY, width: bw, height: r.height * 0.6)
            let p = NSBezierPath(roundedRect: k, xRadius: 2, yRadius: 2)
            if note < 128 && active[note] {
                Rack.darker(color, 0.1).setFill()
                p.fill()
            } else {
                NSGradient(starting: Rack.hex(0x3A2F28), ending: Rack.hex(0x120D0B))?.draw(in: p, angle: 90)
            }
        }
    }
}
