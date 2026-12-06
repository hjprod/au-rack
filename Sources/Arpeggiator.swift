import Foundation
import AudioToolbox
import os

/// Arpeggiator / trance gate, between the MIDI input and the instrument.
///
/// Notes are generated on the audio render thread (instrument pre-render observer), with
/// sample-accurate offsets inside each buffer. Tempo: internal BPM (120 by default) or the
/// incoming MIDI clock when one is present (steps then fall exactly on clock ticks).
final class Arpeggiator {

    // MARK: Settings

    enum Mode: Int, CaseIterable, Codable {
        case up, down, upDown, random, order, chord, harp
        var label: String { ["UP", "DOWN", "U/D", "RND", "ORD", "CHORD", "HARP"][rawValue] }
        /// Order shown in menus and on the MODE screen (raw values are saved in sessions: never reorder them).
        static let displayOrder: [Mode] = [.up, .down, .upDown, .random, .order, .harp, .chord]
    }

    /// HARP: a string rings this many steps at GATE 100 % (strings overlap, as on a harp).
    static let harpRingSteps = 8.0

    struct Rate { let label: String; let beats: Double; let ticks: Int }   // ticks = MIDI clock ticks (24 ppqn)
    static let tempoPresets: [Double] = [90, 100, 110, 120, 124, 125, 126, 128, 130, 132, 134, 136, 138, 140, 145, 150, 160, 174]
    /// Gate detents (fraction of a step). 90 % = a short breath before the next step (and the next
    /// hat / clap), the usual setting for a clean trance gate; 100 % = legato.
    static let gatePresets: [Double] = [0.25, 0.5, 0.75, 0.9, 1.0]

    /// "75 % · 1/32. · 31 ms of air" — what a gate value means at the current rate and tempo.
    static func gateDescription(_ gate: Double, rate: Int, bpm: Double, mode: Mode = .up) -> String {
        let r = rates[min(max(rate, 0), rates.count - 1)]
        if mode == .harp {
            let ms = gate * harpRingSteps * r.beats * 60 / bpm * 1000
            return "\(Int((gate * 100).rounded())) % · " + String(format: L("strings ring %.0f ms"), ms)
        }
        let beats = r.beats * gate                       // note length in quarter notes
        let names: [(Double, String)] = [(1, "1/4"), (0.75, "1/8."), (0.5, "1/8"), (0.375, "1/16."), (1.0 / 3, "1/8T"),
                                         (0.25, "1/16"), (0.1875, "1/32."), (1.0 / 6, "1/16T"), (0.125, "1/32"),
                                         (0.09375, "1/64."), (1.0 / 12, "1/32T"), (0.0625, "1/64")]
        let note = names.first { abs($0.0 - beats) < 0.004 }?.1
        let gapMs = (1 - gate) * r.beats * 60 / bpm * 1000
        var out = "\(Int((gate * 100).rounded())) %"
        if let note { out += " · " + note }
        out += gate >= 0.999 ? " · legato" : String(format: " · %.0f ms", gapMs)
        return out
    }
    static let swingPresets: [Double] = [0, 0.25, 0.5, 0.75]

    /// Rates allowed in CHORD mode: 1/8 (half-time), 1/16 (reference), 1/32 (double-time builds).
    /// 1/4 no longer gates, and triplets make a 16-step pattern drift against the kick.
    static let chordRates: [Int] = [1, 3, 5]
    static func allowedRates(for mode: Mode) -> [Int] { mode == .chord ? chordRates : Array(rates.indices) }

    static let rates: [Rate] = [
        Rate(label: "1/4", beats: 1, ticks: 24),
        Rate(label: "1/8", beats: 0.5, ticks: 12),
        Rate(label: "1/8T", beats: 1.0 / 3, ticks: 8),
        Rate(label: "1/16", beats: 0.25, ticks: 6),
        Rate(label: "1/16T", beats: 1.0 / 6, ticks: 4),
        Rate(label: "1/32", beats: 0.125, ticks: 3),
    ]

    struct Pattern {
        let name: String
        /// Velocity factor per step, 0 = rest (1 = the played velocity).
        let levels: [Double]
        var steps: [Bool] { levels.map { $0 > 0 } }
        init(name: String, levels: [Double]) { self.name = name; self.levels = levels }
        init(name: String, steps: [Bool]) { self.name = name; self.levels = steps.map { $0 ? 1 : 0 } }
        /// "▃▅▇█ · ▇ …" — for menus (bar height = velocity).
        var glyphs: String {
            let bars: [Character] = ["▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"]
            return stride(from: 0, to: 16, by: 4).map { b in
                String(levels[b..<b + 4].map { $0 <= 0 ? "·" : bars[min(7, max(0, Int(($0 * 8).rounded(.up)) - 1))] })
            }.joined(separator: " ")
        }
    }
    /// 16-step trance gate patterns for the CHORD mode, with accents.
    /// "." = rest, "1"…"9" = velocity (9 = the velocity you played, 4 ≈ 45 %).
    static let patterns: [Pattern] = [
        ("GATE1", "9.76.79.8.76.79."),   // classic trance gate
        ("GATE2", "96.97.8.96.97.8."),
        ("PUMP",  "4799479947994799"),   // soft hit on the beat, swelling after it: sidechain pump
        ("OFF8",  "..9...9...9...9."),   // off-beat 8ths
        ("GALOP", "9.789.789.789.78"),   // 8th + two 16ths
        ("3-3-2", "9..7..7.9..7..7."),   // dotted / tresillo
        ("STUT",  "975.975.975.97.8"),   // stutter
        ("STUT2", "975.975.975.975."),   // the same 3-step stutter on all four beats
        ("SYNC",  "9..8..8...9..8.."),   // syncopated stabs
        ("BUILD", "8...8...8.8.6789"),   // build-up fill, rising
    ].map { p in
        Pattern(name: p.0, levels: p.1.map { c in c.wholeNumberValue.map { Double($0) / 9 } ?? 0 })
    }

    /// Bumped when the pattern list changes, to remap the index saved in old settings.
    static let patternsVersion = 3
    /// Pattern names in each earlier list, to remap a saved index by name.
    static let previousPatternLists: [Int: [String]] = [
        1: ["ALL", "OFF8", "GALOP", "3-3-2", "GATE1", "GATE2", "PUMP", "STUT", "SYNC", "BUILD"],
        2: ["GATE1", "GATE2", "PUMP", "OFF8", "GALOP", "3-3-2", "STUT", "SYNC", "BUILD"],
    ]

    struct Settings: Codable, Equatable {
        var enabled = false
        var mode: Mode = .up
        var rate = 3            // 1/16
        var pattern = 0         // GATE1
        var patternsVersion: Int? = Arpeggiator.patternsVersion
        var octaves = 1         // 1…4
        var gate = 0.5          // 0.05…1 of a step
        var swing = 0.0         // 0…1 (1 = dotted feel)
        var latch = false
        var bpm = 120.0
        /// IN switch off: notes go straight to the instrument; the arpeggiator keeps counting in time.
        var muted: Bool? = nil

        /// Switching to a mode. Entering HARP sets its starting point: 1/16T (sextuplets), 4 octaves,
        /// LATCH on — then everything can be changed as usual.
        mutating func select(_ m: Mode) {
            if m == .harp && mode != .harp {
                beforeHarp = BeforeHarp(rate: rate, octaves: octaves, latch: latch)
                rate = 4; octaves = 4; latch = true
            } else if m != .harp && mode == .harp, let b = beforeHarp {
                // leaving HARP: back to the settings the other modes had
                rate = Arpeggiator.allowedRates(for: m).contains(b.rate) ? b.rate : 3
                octaves = b.octaves; latch = b.latch
                beforeHarp = nil
            }
            mode = m
        }
        /// RATE / OCT / LATCH as they were before entering HARP (restored on the way out).
        struct BeforeHarp: Codable, Equatable { var rate: Int; var octaves: Int; var latch: Bool }
        var beforeHarp: BeforeHarp? = nil

        /// Settings saved with an earlier pattern list: find the same pattern by name.
        mutating func migrate() {
            let v = patternsVersion ?? 1
            if v != Arpeggiator.patternsVersion, let old = Arpeggiator.previousPatternLists[v] {
                let name = old.indices.contains(pattern) ? old[pattern] : "GATE1"
                pattern = Arpeggiator.patterns.firstIndex { $0.name == name } ?? 0   // ALL → GATE1
            }
            patternsVersion = Arpeggiator.patternsVersion
        }
    }

    // MARK: State (guarded by `lock`)

    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var s = Settings()
    private var held: [(note: UInt8, vel: UInt8)] = []        // physically held, in play order
    private var latched: [(note: UInt8, vel: UInt8)] = []
    // clock
    private var tickHostTimes: [UInt64] = []
    private var tickCount = -1
    private var clockEMA = 0.0                                 // seconds per tick
    private var lastTickHost: UInt64 = 0
    private var startPending = false
    // render-thread state
    private var running = false
    private var gridTime = 0.0, nextStep = 0.0
    private var stepIndex = 0, seqIndex = 0
    private var pendingOffs: [(time: Double, note: UInt8)] = []
    private var sounding = [Bool](repeating: false, count: 128)
    private var allOffPending = false
    private var muteOffPending = false                         // bypass switched on: stop the arpeggio's notes
    private var direct = [Bool](repeating: false, count: 128)  // notes played straight through while bypassed
    private var directOffPending = false                       // bypass switched off: release those notes
    private var beatFlash = 0.0                                // host seconds of the last on-beat step
    // shared bar grid with the drum module
    private var gridLocked = false
    private var gridOrigin: Double?                            // sample time of a downbeat
    private var realignPending = false
    private var gridBPM = 0.0                                  // tempo the origin refers to
    private var lastFired = -1                                 // last step index fired on the locked grid
    private var lastStepSize = 0.0                             // step length used by lastFired (rate / tempo)

    init() {}
    deinit { lock.deinitialize(count: 1); lock.deallocate() }

    private func withLock<T>(_ f: () -> T) -> T { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return f() }

    var settings: Settings {
        get { withLock { s } }
        set {
            withLock {
                let wasOn = s.enabled
                let wasMuted = s.muted == true
                if s.latch && !newValue.latch { latched = held }
                s = newValue
                s.octaves = min(max(s.octaves, 1), 4)
                s.gate = min(max(s.gate, 0.05), 1)
                s.swing = min(max(s.swing, 0), 1)
                s.bpm = min(max(s.bpm, 30), 300)
                if !Arpeggiator.allowedRates(for: s.mode).contains(s.rate) { s.rate = 3 }   // CHORD: back to 1/16
                if wasOn && !s.enabled { latched = []; allOffPending = true }
                let muted = s.muted == true
                if muted && !wasMuted { muteOffPending = true }
                if !muted && wasMuted { directOffPending = true }
            }
        }
    }

    var isOn: Bool { withLock { s.enabled } }
    var isMuted: Bool { withLock { s.muted == true } }

    /// Tempo actually used, and whether it comes from the MIDI clock.
    var tempo: (bpm: Double, external: Bool) {
        withLock {
            let ext = clockActive(now: mach_absolute_time())
            return (ext && clockEMA > 0 ? 60 / (clockEMA * 24) : s.bpm, ext)
        }
    }

    /// Current 16-step position (for the pattern display), -1 when stopped.
    var currentStep: Int { withLock { running ? (max(0, stepIndex - 1) % 16) : -1 } }

    /// Notes the arpeggiator is currently playing (mini keyboard).
    var soundingNotes: [Bool] { withLock { sounding } }

    /// True during ~80 ms after each beat (LED blink).
    var beatLit: Bool { withLock { running && hostSeconds(mach_absolute_time()) - beatFlash < 0.08 } }

    // MARK: Input (MIDI thread / main thread)

    /// Returns true if the event was taken by the arpeggiator (note on/off while enabled).
    func noteIn(_ status: UInt8, _ d1: UInt8, _ d2: UInt8) -> Bool {
        let kind = status & 0xF0
        guard kind == 0x80 || kind == 0x90 else { return false }
        return withLock {
            guard s.enabled else { return false }
            let note = d1 & 0x7F
            if kind == 0x90 && d2 > 0 {
                if s.latch && held.isEmpty { latched = [] }    // new chord replaces the latched one
                held.removeAll { $0.note == note }
                held.append((note: note, vel: d2))
                if s.latch { latched.removeAll { $0.note == note }; latched.append((note: note, vel: d2)) }
            } else {
                held.removeAll { $0.note == note }
            }
            // Bypassed: the chord is still tracked (it plays again when IN is back on),
            // but the notes themselves go straight to the instrument.
            if s.muted == true, kind == 0x90 && d2 > 0 { direct[Int(note)] = true; return false }
            if direct[Int(note)], !(kind == 0x90 && d2 > 0) { direct[Int(note)] = false; return false }
            return true
        }
    }

    /// MIDI real-time: clock (F8), start (FA), continue (FB), stop (FC).
    func clockIn(_ status: UInt8, hostTime: UInt64) {
        let t = hostTime != 0 ? hostTime : mach_absolute_time()
        withLock {
            switch status {
            case 0xF8:
                if lastTickHost != 0 {
                    let dt = hostSeconds(t) - hostSeconds(lastTickHost)
                    if dt > 0.004 && dt < 0.1 { clockEMA = clockEMA == 0 ? dt : clockEMA * 0.9 + dt * 0.1 }
                }
                lastTickHost = t
                if tickHostTimes.count < 256 { tickHostTimes.append(t) }
            case 0xFA: startPending = true
            case 0xFC: break
            default: break
            }
        }
    }

    func reset() { withLock { held = []; latched = []; allOffPending = true } }

    /// Space bar: stop / restart without forgetting the latched chord.
    func pause() { withLock { s.enabled = false; allOffPending = true } }
    func resume() { withLock { s.enabled = true; running = false } }

    /// While the drums play, the arpeggiator starts on their bar grid (and re-aligns when they start).
    func setGridLocked(_ on: Bool) {
        withLock {
            if on != gridLocked { gridLocked = on; gridOrigin = nil; realignPending = on }
        }
    }

    /// Tempo and downbeat for the drum module (render thread). Sets the origin on first use.
    func gridForDrums(start: Double, hostTime: UInt64, sampleRate: Double) -> (bpm: Double, origin: Double)? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        defer { os_unfair_lock_unlock(lock) }
        let ext = clockActive(now: hostTime)
        let bpm = ext && clockEMA > 0 ? 60 / (clockEMA * 24) : s.bpm
        anchorGrid(start: start, bpm: bpm, sampleRate: sampleRate)
        return (bpm, gridOrigin ?? start)
    }

    /// Keeps the musical position when the tempo changes: the downbeat origin is moved so that
    /// "beat 37.25" at this instant stays beat 37.25 at the new tempo — drums and arpeggio, which
    /// both count from this origin, stay locked together.
    private func anchorGrid(start: Double, bpm: Double, sampleRate: Double) {
        guard let o = gridOrigin else { gridOrigin = start; gridBPM = bpm; return }
        if gridBPM > 0, abs(gridBPM - bpm) > 1e-9 {
            let beats = (start - o) / (sampleRate * 60 / gridBPM)
            gridOrigin = start - beats * (sampleRate * 60 / bpm)
        }
        gridBPM = bpm
    }

    // MARK: Render thread

    /// Called before each render of the instrument. `send(status, d1, d2, offset)`.
    func render(sampleTime: Double, hostTime: UInt64, frames: Int, sampleRate: Double,
                send: (UInt8, UInt8, UInt8, Int) -> Void) {
        guard os_unfair_lock_trylock(lock) else { return }
        defer { os_unfair_lock_unlock(lock) }
        let start = sampleTime, end = sampleTime + Double(frames)
        let rate = Arpeggiator.rates[min(max(s.rate, 0), Arpeggiator.rates.count - 1)]
        let ext = clockActive(now: hostTime)
        let bpm = ext && clockEMA > 0 ? 60 / (clockEMA * 24) : s.bpm
        let sps = sampleRate * 60 / bpm * rate.beats
        let active = s.latch ? latched : held

        if muteOffPending {
            muteOffPending = false
            pendingOffs.removeAll()
            for n in 0..<128 where sounding[n] { send(0x80, UInt8(n), 0, 0); sounding[n] = false }
        }
        if directOffPending {
            directOffPending = false
            for n in 0..<128 where direct[n] { send(0x80, UInt8(n), 0, 0); direct[n] = false }
        }

        if allOffPending || !s.enabled || active.isEmpty {
            allOffPending = false
            flushOffs(before: .infinity, start: start, send: send)
            for n in 0..<128 where sounding[n] { send(0x80, UInt8(n), 0, 0); sounding[n] = false }
            if !ext { running = false }
            if ext { consumeTicks(hostTime: hostTime, start: start, sampleRate: sampleRate, rate: rate) { _, _ in } }
            if !s.enabled { tickHostTimes.removeAll(); seqIndex = 0 }
            return
        }

        if ext {
            // Steps fall on MIDI clock ticks: one step every `rate.ticks` ticks.
            running = true
            let swingOffset = s.swing * sps * 0.5
            consumeTicks(hostTime: hostTime, start: start, sampleRate: sampleRate, rate: rate) { time, idx in
                var t = time
                if idx % 2 == 1 { t += swingOffset }
                self.flushOffs(before: t, start: start, send: send)
                self.fireStep(index: idx, at: t, start: start, sps: sps, active: active, hostTime: hostTime,
                              sampleRate: sampleRate, send: send)
            }
        } else if gridLocked {
            // Locked to the drums: step k falls at origin + k·step, so a tempo change (re-anchored
            // origin) moves drums and arpeggio together.
            anchorGrid(start: start, bpm: bpm, sampleRate: sampleRate)
            let o = gridOrigin ?? start
            // A rate change (1/16 → 1/8…) changes what a step index means: re-count from the origin,
            // otherwise the next step lands far in the future and the latched chord goes silent.
            let rateChanged = lastStepSize > 0 && abs(lastStepSize - sps * bpm) > 1e-6 * lastStepSize
            if !running || realignPending || rateChanged {
                if !running { seqIndex = 0 }
                running = true
                realignPending = false
                lastFired = Int(((start - o) / sps).rounded(.up)) - 1
            }
            lastStepSize = sps * bpm                         // tempo-independent: changes only with the rate
            var k = lastFired + 1
            if o + Double(k) * sps < start - sps { k = Int(((start - o) / sps).rounded(.up)) }   // far behind: skip ahead
            let swingOffset = s.swing * sps * 0.5
            while true {
                let t = o + Double(k) * sps + (((k % 2) + 2) % 2 == 1 ? swingOffset : 0)
                if t >= end { break }
                flushOffs(before: t, start: start, send: send)
                fireStep(index: max(0, k), at: max(t, start), start: start, sps: sps, active: active, hostTime: hostTime,
                         sampleRate: sampleRate, send: send)
                lastFired = k
                stepIndex = k + 1
                k += 1
            }
        } else {
            if !running || realignPending {
                if !running { seqIndex = 0 }
                running = true
                realignPending = false
                if gridLocked, let o = gridOrigin {
                    // start on the drums' grid: next step boundary, pattern index counted from the downbeat
                    let k = ((start - o) / sps).rounded(.up)
                    gridTime = o + k * sps
                    stepIndex = Int(k)
                } else {
                    gridTime = start
                    stepIndex = 0
                }
                nextStep = gridTime + (stepIndex % 2 == 1 ? s.swing * sps * 0.5 : 0)
            }
            if nextStep < start - sps {                                        // resync after a hiccup
                if gridLocked, let o = gridOrigin {
                    let k = ((start - o) / sps).rounded(.up)
                    gridTime = o + k * sps
                    stepIndex = Int(k)
                } else { gridTime = start }
                nextStep = gridTime
            }
            while nextStep < end {
                flushOffs(before: nextStep, start: start, send: send)
                fireStep(index: stepIndex, at: nextStep, start: start, sps: sps, active: active, hostTime: hostTime,
                         sampleRate: sampleRate, send: send)
                stepIndex += 1
                gridTime += sps
                nextStep = gridTime + (stepIndex % 2 == 1 ? s.swing * sps * 0.5 : 0)
            }
        }
        flushOffs(before: end, start: start, send: send)
    }

    private func fireStep(index: Int, at time: Double, start: Double, sps: Double,
                          active: [(note: UInt8, vel: UInt8)], hostTime: UInt64, sampleRate: Double,
                          send: (UInt8, UInt8, UInt8, Int) -> Void) {
        let pattern = Arpeggiator.patterns[min(max(s.pattern, 0), Arpeggiator.patterns.count - 1)]
        if index % 4 == 0 {
            beatFlash = hostSeconds(hostTime) + max(0, time - start) / sampleRate
        }
        // Gate patterns shape the CHORD mode (trance gate); arpeggios play every step.
        let level = s.mode == .chord ? pattern.levels[index % 16] : 1
        if level <= 0 { return }
        if s.muted == true { if s.mode != .chord { seqIndex += 1 }; return }   // bypassed: keep counting, play nothing
        let offset = max(0, Int(time - start))
        var notes: [(note: UInt8, vel: UInt8)]
        if s.mode == .chord {
            notes = active
        } else {
            let seq = sequence(active)
            guard !seq.isEmpty else { return }
            let i = seqIndex % seq.count
            var pick = s.mode == .random ? seq[Int.random(in: 0..<seq.count)] : seq[i]
            if s.mode == .harp {
                // harp dynamics: swell on the way up, peak on the top string, fade on the way down
                let n = seq.count, peak = max(1, (n + 2) / 2 - 1)
                let x = i <= peak ? Double(i) / Double(peak) : Double(n - i) / Double(max(1, n - peak))
                pick.vel = UInt8(max(1, min(127, (Double(pick.vel) * (0.55 + 0.45 * x)).rounded())))
            }
            seqIndex += 1
            notes = [pick]
        }
        // HARP: strings keep ringing under the next ones
        let off = s.mode == .harp ? time + s.gate * Arpeggiator.harpRingSteps * sps : time + s.gate * sps
        for n in notes {
            if sounding[Int(n.note)] {
                send(0x80, n.note, 0, offset)
                pendingOffs.removeAll { $0.note == n.note }
            }
            send(0x90, n.note, UInt8(max(1, min(127, (Double(n.vel) * level).rounded()))), offset)
            sounding[Int(n.note)] = true
            pendingOffs.append((time: off, note: n.note))
        }
    }

    private func sequence(_ active: [(note: UInt8, vel: UInt8)]) -> [(note: UInt8, vel: UInt8)] {
        if s.mode == .harp { return Arpeggiator.harpArpeggio(active, octaves: s.octaves) }
        var base = active
        if s.mode == .up || s.mode == .upDown || s.mode == .random { base.sort { $0.note < $1.note } }
        if s.mode == .down { base.sort { $0.note > $1.note } }
        var seq: [(note: UInt8, vel: UInt8)] = []
        let octs = s.mode == .down ? Array((0..<s.octaves).reversed()) : Array(0..<s.octaves)
        for o in octs {
            for n in base where Int(n.note) + 12 * o <= 127 { seq.append((note: n.note + UInt8(12 * o), vel: n.vel)) }
        }
        if s.mode == .upDown && seq.count > 2 { seq += seq.dropFirst().dropLast().reversed() }
        return seq
    }

    /// HARP: the chord as a harpist writes it in an orchestral score. Open fifth in the bass
    /// (root, 5th), then the chord tones in close position from the octave up, `octaves` octaves
    /// above the lowest held note, then back down: C G | C E G | C E G | C… — only the notes you hold.
    static func harpArpeggio(_ active: [(note: UInt8, vel: UInt8)], octaves: Int) -> [(note: UInt8, vel: UInt8)] {
        guard let low = active.min(by: { $0.note < $1.note }) else { return [] }
        let root = Int(low.note)
        let pcs = Set(active.map { (Int($0.note) - root + 120) % 12 })
        let vel = UInt8(active.map { Int($0.vel) }.max() ?? 100)
        let top = min(127, root + 12 * max(1, octaves))
        var notes = [root]
        if pcs.contains(7), root + 7 <= top { notes.append(root + 7) }   // open fifth in the bass
        if root + 12 <= top {
            for n in (root + 12)...top where pcs.contains((n - root) % 12) { notes.append(n) }
        }
        let up = notes.map { (note: UInt8($0), vel: vel) }
        return up.count > 2 ? up + up.dropFirst().dropLast().reversed() : up
    }

    private func flushOffs(before t: Double, start: Double, send: (UInt8, UInt8, UInt8, Int) -> Void) {
        guard !pendingOffs.isEmpty else { return }
        var keep: [(time: Double, note: UInt8)] = []
        for p in pendingOffs {
            if p.time <= t {
                send(0x80, p.note, 0, max(0, Int(p.time - start)))
                sounding[Int(p.note)] = false
            } else { keep.append(p) }
        }
        pendingOffs = keep
    }

    /// Converts the clock ticks received so far into step times inside this buffer.
    private func consumeTicks(hostTime: UInt64, start: Double, sampleRate: Double, rate: Rate,
                              fire: (Double, Int) -> Void) {
        if startPending { startPending = false; tickCount = -1; seqIndex = 0 }
        let bufferHost = hostSeconds(hostTime)
        for t in tickHostTimes {
            tickCount += 1
            let time = start + max(0, (hostSeconds(t) - bufferHost) * sampleRate)
            if tickCount == 0 && gridLocked { gridOrigin = time }      // MIDI Start = downbeat for the drums too
            guard tickCount % rate.ticks == 0 else { continue }
            stepIndex = tickCount / rate.ticks
            fire(time, stepIndex)
            stepIndex += 1
        }
        tickHostTimes.removeAll(keepingCapacity: true)
    }

    private func clockActive(now: UInt64) -> Bool {
        lastTickHost != 0 && hostSeconds(now) - hostSeconds(lastTickHost) < 0.3
    }

    private static let timebase: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom) / 1e9
    }()
    private func hostSeconds(_ t: UInt64) -> Double { Double(t) * Arpeggiator.timebase }
}
