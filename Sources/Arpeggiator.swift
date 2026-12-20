import Foundation
import AudioToolbox
import os

/// Arpeggiator / trance gate, between the MIDI input and the instrument.
///
/// Notes are generated on the audio render thread (instrument pre-render observer), with
/// sample-accurate offsets inside each buffer. Tempo: AU Rack's own BPM (incoming MIDI clock is
/// deliberately ignored). Nothing is allocated on the render thread: the note sequence is built
/// when the held notes or the settings change, not at each step.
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

    struct Rate { let label: String; let beats: Double }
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
        Rate(label: "1/4", beats: 1),
        Rate(label: "1/8", beats: 0.5),
        Rate(label: "1/8T", beats: 1.0 / 3),
        Rate(label: "1/16", beats: 0.25),
        Rate(label: "1/16T", beats: 1.0 / 6),
        Rate(label: "1/32", beats: 0.125),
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
        /// LATCH on — then everything can be changed as usual, but SWING, which stays at 0 (a harp
        /// sweep keeps its strings even).
        mutating func select(_ m: Mode) {
            if m == .harp && mode != .harp {
                beforeHarp = BeforeHarp(rate: rate, octaves: octaves, latch: latch, swing: swing, gate: gate)
                rate = 4; octaves = 4; latch = true; swing = 0
                gate = harpRing ?? 0.5                     // RING: HARP's own, as it was last left
            } else if m != .harp && mode == .harp {
                harpRing = gate
                if let b = beforeHarp {
                    // leaving HARP: back to the settings the other modes had
                    rate = Arpeggiator.allowedRates(for: m).contains(b.rate) ? b.rate : 3
                    octaves = b.octaves; latch = b.latch; swing = b.swing ?? swing; gate = b.gate ?? 0.5
                } else {
                    gate = 0.5
                }
                beforeHarp = nil
            }
            mode = m
        }
        /// RING (the GATE knob in HARP): kept apart from the other modes' GATE.
        var harpRing: Double? = nil
        /// RATE / OCT / LATCH / SWING / GATE as they were before entering HARP (restored on the way out).
        struct BeforeHarp: Codable, Equatable {
            var rate: Int; var octaves: Int; var latch: Bool; var swing: Double? = nil; var gate: Double? = nil
        }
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
    /// Notes to play in turn (arpeggio modes), rebuilt by `rebuildSequence()` whenever the held
    /// notes or the settings change — never on the render thread.
    private var seq: [(note: UInt8, vel: UInt8)] = []
    /// HARP: the next chord, waiting for the harpist to come back down to the bass string. Swapped
    /// with `seq` on the render thread (no allocation there: the old storage is freed off it later).
    private var nextSeq: [(note: UInt8, vel: UInt8)] = []
    private var nextPending = false
    // HARP: a cycle (bass string → top → back) fills whole bars, starting on a downbeat
    private var harpAnchor = 0.0                               // sample time of the current cycle's bass string
    private var harpBPM = 0.0                                  // tempo harpAnchor refers to
    private var harpPos = 0                                    // next string in the cycle
    private var harpDelay = 0.0                                // that string's touch (samples late)
    private var harpSwapAt: Double?                            // the beat a new chord comes in on
    private var harpFingers = 0                                // strings since the hand took its position
    private var harpDampMask: UInt16 = 0                       // pitch classes of the new chord
    private var harpDampPending = false                        // damp the others on its first string
    private var harpGatherUntil: Double?                       // first string: the chord's keys gathered
    private var nextVersion = 0, harpSeenVersion = 0           // a key of the next chord came in
    /// A chord's keys never land together: the harp waits this long after the first key before a
    /// starting chord's first string, and a new chord comes in on a beat at least `harpGatherChange`
    /// after its last key — never on a stray first key, never a note played then corrected.
    static let harpGather = 0.04
    static let harpGatherChange = 0.08
    /// HARP sweeps 2 to 4 octaves (over one, it is no longer a harp gesture).
    static let harpMinOctaves = 2
    /// A concert harp (47 strings): C1 to G7.
    static let harpLowest = 24, harpHighest = 103
    /// The hands' split on the harp: the left hand plays below C4, the right hand from it.
    static let harpHandSplit: UInt8 = 60
    private var harpRand: UInt32 = 0x9E37_79B9                 // xorshift: no allocation, no system call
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
    // shared bar grid with the drum module
    private var gridLocked = false
    private var gridOrigin: Double?                            // sample time of a downbeat
    private var realignPending = false
    private var gridBPM = 0.0                                  // tempo the origin refers to
    private var lastFired = -1                                 // last step index fired on the locked grid
    private var lastStepSize = 0.0                             // step length used by lastFired (rate / tempo)
    private var chordStep: (time: Double, off: Double, level: Double)?   // last CHORD step (late keys join it)
    // AUTOSTART: when nothing plays, the first note played is beat 1 of the grid
    private var autostartOn = UserDefaults.standard.object(forKey: "autostart") as? Bool ?? true
    private var armed = true                                   // waiting for a first note (DRUMS silent meanwhile)
    private var restartPending = false                         // first note in: the grid restarts at the next render
    private var drumsAudible = false                           // DRUMS on and not muted
    private var playedDown = Set<UInt8>()                      // keys physically down (all notes played)
    private var lastPlayedOn: UInt64 = 0
    private var pedalDown = false                              // sustain pedal (CC64): notes still ringing
    private var lastRelease: UInt64 = 0                        // last key or pedal let go
    // render timeline (sample time of the cycle seen last): an engine restart sends it back to 0
    private var cycleStartSeen: Double?, cycleEndSeen: Double?

    init() { pendingOffs.reserveCapacity(512); armed = autostartOn }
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
                s.octaves = min(max(s.octaves, s.mode == .harp ? Arpeggiator.harpMinOctaves : 1), 4)
                s.gate = min(max(s.gate, 0.05), 1)
                s.swing = s.mode == .harp ? 0 : min(max(s.swing, 0), 1)   // HARP: no swing
                s.bpm = min(max(s.bpm, 30), 300)
                if !Arpeggiator.allowedRates(for: s.mode).contains(s.rate) { s.rate = 3 }   // CHORD: back to 1/16
                if wasOn && !s.enabled { latched = []; allOffPending = true }
                let muted = s.muted == true
                if muted && !wasMuted { muteOffPending = true }
                if !muted && wasMuted { directOffPending = true }
                rebuildSequence()
            }
        }
    }

    var isOn: Bool { withLock { s.enabled } }
    var isMuted: Bool { withLock { s.muted == true } }

    /// Tempo in use. `external` is always false: incoming MIDI clock is ignored (kept in the
    /// signature for the displays, which can still show an external clock).
    var tempo: (bpm: Double, external: Bool) { withLock { (s.bpm, false) } }

    /// Current 16-step position (for the pattern display), -1 when stopped.
    var currentStep: Int { withLock { running ? (max(0, stepIndex - 1) % 16) : -1 } }

    /// Notes the arpeggiator is currently playing (mini keyboard).
    var soundingNotes: [Bool] { withLock { sounding } }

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
            rebuildSequence()
            // Bypassed: the chord is still tracked (it plays again when IN is back on),
            // but the notes themselves go straight to the instrument.
            if s.muted == true, kind == 0x90 && d2 > 0 { direct[Int(note)] = true; return false }
            if direct[Int(note)], !(kind == 0x90 && d2 > 0) { direct[Int(note)] = false; return false }
            return true
        }
    }

    func reset() { withLock { held = []; latched = []; seq = []; nextSeq = []; nextPending = false; allOffPending = true } }

    /// While the drums play, the arpeggiator starts on their bar grid (and re-aligns when they start).
    var isGridLocked: Bool { withLock { gridLocked } }

    /// `sounding`: the instrument is making sound right now (its own arpeggiator or sequencer in latch,
    /// a pad held by the sustain…), which AU Rack can't see from the notes: the DRUMS then start at once.
    func setGridLocked(_ on: Bool, sounding: Bool = false) {
        withLock {
            if on != gridLocked {
                // the running bar grid is kept (the plugins' own arpeggiators and sequencers follow
                // it): DRUMS switched on join it on the next step; only AUTOSTART restarts it
                gridLocked = on; realignPending = on
                // DRUMS switched on while nothing plays: they wait for the first note (beat 1 on it)
                if on && autostartOn && !arpActive && playedDown.isEmpty { armed = !sounding }
            }
        }
    }

    /// AUTOSTART on (default): when nothing plays, the first note is beat 1. Off: the grid just runs.
    var autostart: Bool {
        get { withLock { autostartOn } }
        set {
            withLock {
                autostartOn = newValue
                if !newValue { armed = false; restartPending = false }
            }
            UserDefaults.standard.set(newValue, forKey: "autostart")
        }
    }

    private var arpActive: Bool { s.enabled && s.muted != true && !(s.latch ? latched : held).isEmpty }

    /// DRUMS on and not muted (from AudioRack.setDrums).
    func setDrumsAudible(_ on: Bool) { withLock { drumsAudible = on } }

    /// A session opened with the DRUMS on: they wait for the first note (AUTOSTART on, nothing playing).
    func armIfQuiet() { withLock { if autostartOn && !arpActive && playedDown.isEmpty { armed = true } } }

    /// Groove brought back by hand (Space): no more waiting for a note.
    func disarmGroove() { withLock { armed = false } }

    /// Groove brought back by Space (AUTOSTART on): it starts again from scratch — the latched
    /// chord is let go, and the next chord you play is beat 1 for the arpeggio and the DRUMS.
    /// Keys still held when Space is pressed: they play at once, on the running grid.
    /// Returns true when the groove waits for that chord.
    @discardableResult
    func resumeGroove() -> Bool {
        withLock {
            guard autostartOn else { armed = false; return false }
            if held.isEmpty && playedDown.isEmpty {
                latched = []
                rebuildSequence()
                allOffPending = true
                armed = true
            } else {
                armed = false
            }
            return armed
        }
    }

    @discardableResult
    func played(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, hostTime: UInt64) -> Bool {
        let kind = status & 0xF0
        return withLock {
            let note = d1 & 0x7F
            if kind == 0xB0 && note == 64 {                                   // sustain pedal
                let down = d2 >= 64
                if pedalDown && !down { lastRelease = hostTime }
                pedalDown = down
                return false
            }
            if kind == 0x80 || (kind == 0x90 && d2 == 0) { playedDown.remove(note); lastRelease = hostTime; return false }
            guard kind == 0x90 else { return false }
            guard autostartOn else { playedDown.insert(note); return false }
            let twoBars = 8 * 60 / max(s.bpm, 1)
            // silent for 2 bars: no key down, pedal up, both for 2 bars since the last one let go
            if !armed, !drumsAudible, !arpActive, playedDown.isEmpty, !pedalDown,
               hostSeconds(hostTime) - hostSeconds(max(lastPlayedOn, lastRelease)) > twoBars { armed = true }
            playedDown.insert(note)
            lastPlayedOn = hostTime
            guard armed else { return false }
            armed = false
            restartPending = true
            return true
        }
    }

    /// Under the lock, render thread. The engine restarts (an effect added, the output changed…) and
    /// its sample time starts again from 0: every time kept on the old timeline (downbeat, next
    /// step, notes to release) is moved by the same amount, so the bar grid goes on where it was —
    /// the DRUMS and ARP keep their phase, and no note is left hanging. (Forward jumps — cycles
    /// dropped under load — are real time passing: the grid keeps running through them.)
    private func followTimeline(start: Double, frames: Int) {
        defer { if start != cycleStartSeen { cycleStartSeen = start; cycleEndSeen = start + Double(frames) } }
        guard let s0 = cycleStartSeen, let e0 = cycleEndSeen, start != s0, start < e0 - 0.5 else { return }
        let shift = start - e0
        gridOrigin = gridOrigin.map { $0 + shift }
        gridTime += shift
        nextStep += shift
        harpAnchor += shift
        harpSwapAt = harpSwapAt.map { $0 + shift }
        harpGatherUntil = harpGatherUntil.map { $0 + shift }
        restartedAt = restartedAt.map { $0 + shift }
        if let c = chordStep { chordStep = (time: c.time + shift, off: c.off + shift, level: c.level) }
        for i in pendingOffs.indices { pendingOffs[i].time += shift }
    }

    /// Under the lock, render thread: beat 1 = the start of the NEXT cycle. The DRUMS and the ARP
    /// render at different moments of a cycle (either may take the restart first, and the other may
    /// already have rendered this one): a beat 1 in the cycle still ahead is one both play together,
    /// to the sample (≈ 3 ms after the note).
    private var restartedAt: Double?
    private func consumeRestart(start: Double, frames: Int, bpm: Double) {
        guard restartPending else { return }
        restartPending = false
        gridOrigin = start + Double(frames)
        gridBPM = bpm
        realignPending = true
        running = false
        restartedAt = gridOrigin
    }

    /// Tempo and downbeat for the drum module (render thread). Sets the origin on first use.
    /// `waiting`: no first note yet (AUTOSTART) — the drums stay silent.
    func gridForDrums(start: Double, frames: Int, hostTime: UInt64, sampleRate: Double) -> (bpm: Double, origin: Double, waiting: Bool)? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        defer { os_unfair_lock_unlock(lock) }
        let bpm = s.bpm
        followTimeline(start: start, frames: frames)
        consumeRestart(start: start, frames: frames, bpm: bpm)
        anchorGrid(start: start, bpm: bpm, sampleRate: sampleRate)
        return (bpm, gridOrigin ?? start, armed)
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
        let bpm = s.bpm
        let sps = sampleRate * 60 / bpm * rate.beats
        let active = s.latch ? latched : held
        followTimeline(start: start, frames: frames)
        consumeRestart(start: start, frames: frames, bpm: bpm)

        if muteOffPending {
            muteOffPending = false
            pendingOffs.removeAll(keepingCapacity: true)
            for n in 0..<128 where sounding[n] { send(0x80, UInt8(n), 0, 0); sounding[n] = false }
        }
        if directOffPending {
            directOffPending = false
            for n in 0..<128 where direct[n] { send(0x80, UInt8(n), 0, 0); direct[n] = false }
        }

        if allOffPending || !s.enabled {
            // switched off / reset: everything stops now
            allOffPending = false
            flushOffs(before: end, start: start, send: send)
            pendingOffs.removeAll(keepingCapacity: true)
            for n in 0..<128 where sounding[n] { send(0x80, UInt8(n), 0, 0); sounding[n] = false }
            running = false
            if !s.enabled { seqIndex = 0 }
            return
        }
        if active.isEmpty {
            // keys let go: no new step, the notes playing finish their gate, each at its own sample
            // (sent ahead, a note-off planned later could cut the same note played again meanwhile)
            flushOffs(before: end, start: start, send: send)
            running = false
            return
        }

        if s.mode == .harp {
            renderHarp(start: start, end: end, rateBeats: rate.beats, bpm: bpm, sampleRate: sampleRate, send: send)
            flushOffs(before: end, start: start, send: send)
            return
        }

        if gridLocked {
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
            var k = max(lastFired + 1, 0)                    // never a step before beat 1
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
                    gridTime = max(restartedAt ?? start, start)      // a restart: on its beat 1
                    stepIndex = 0
                }
                restartedAt = nil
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
        catchLateChordNotes(active, start: start, sampleRate: sampleRate, send: send)
        flushOffs(before: end, start: start, send: send)
    }

    /// CHORD: the keys of a chord never land together (a few ms to a few tens of ms apart). Keys
    /// arriving up to 40 ms after a step join it at once — a first chord on beat 1 (AUTOSTART) plays
    /// whole instead of its first key only.
    private func catchLateChordNotes(_ active: [(note: UInt8, vel: UInt8)], start: Double, sampleRate: Double,
                                     send: (UInt8, UInt8, UInt8, Int) -> Void) {
        guard s.mode == .chord, s.muted != true, let c = chordStep,
              start - c.time < 0.04 * sampleRate, c.off > start else { return }
        for n in active where !sounding[Int(n.note)] {
            send(0x90, n.note, UInt8(max(1, min(127, (Double(n.vel) * c.level).rounded()))), 0)
            sounding[Int(n.note)] = true
            pendingOffs.append((time: c.off, note: n.note))
        }
    }

    private func fireStep(index: Int, at time: Double, start: Double, sps: Double,
                          active: [(note: UInt8, vel: UInt8)], hostTime: UInt64, sampleRate: Double,
                          send: (UInt8, UInt8, UInt8, Int) -> Void) {
        let pattern = Arpeggiator.patterns[min(max(s.pattern, 0), Arpeggiator.patterns.count - 1)]
        // Gate patterns shape the CHORD mode (trance gate); arpeggios play every step.
        let level = s.mode == .chord ? pattern.levels[index % 16] : 1
        if level <= 0 { return }
        let offset = max(0, Int(time - start))
        if s.muted == true { if s.mode != .chord { seqIndex += 1 }; return }   // bypassed: keep counting, play nothing
        let off = time + s.gate * sps
        func play(_ note: UInt8, _ vel: UInt8) {
            if sounding[Int(note)] {
                send(0x80, note, 0, offset)
                pendingOffs.removeAll { $0.note == note }
            }
            send(0x90, note, UInt8(max(1, min(127, (Double(vel) * level).rounded()))), offset)
            sounding[Int(note)] = true
            pendingOffs.append((time: off, note: note))
        }
        if s.mode == .chord {
            for n in active { play(n.note, n.vel) }
            chordStep = (time: time, off: off, level: level)
            return
        }
        guard !seq.isEmpty else { return }
        let i = seqIndex % seq.count
        let pick = s.mode == .random ? seq[Int.random(in: 0..<seq.count)] : seq[i]
        seqIndex += 1
        play(pick.note, pick.vel)
    }

    /// HARP, as a harpist plays it in an orchestra: one cycle (bass string, up to the top, back
    /// down) fills whole bars — 1, 2 or 4, the nearest to what RATE and OCT would give — and starts
    /// on a downbeat, the strings evenly spread across it. A new chord comes in on the next beat,
    /// where the hand is, going on in the same direction; the strings of the old chord that are
    /// not in the new one are damped then. Each string but the bass is touched a hair late (0–4 ms) and a hair softer or louder
    /// (±5 %), like a finger; the bass string falls exactly on the downbeat.
    private func renderHarp(start: Double, end: Double, rateBeats: Double, bpm: Double, sampleRate: Double,
                            send: (UInt8, UInt8, UInt8, Int) -> Void) {
        let beat = sampleRate * 60 / bpm
        let cycle = Arpeggiator.harpCycleBeats(rateBeats: rateBeats, octaves: s.octaves) * beat
        if gridLocked { anchorGrid(start: start, bpm: bpm, sampleRate: sampleRate) }
        if running, harpBPM > 0, abs(harpBPM - bpm) > 1e-9 {
            // tempo change: the cycle keeps its musical position
            harpAnchor = start - (start - harpAnchor) / (sampleRate * 60 / harpBPM) * beat
            harpSwapAt = nil                                           // counted again at the new tempo
        }
        harpBPM = bpm
        if !running || realignPending {
            running = true
            realignPending = false
            harpDelay = 0
            harpSwapAt = nil
            harpSeenVersion = nextVersion
            if gridLocked, let o = gridOrigin {
                // joining the drums' bars: the cycle in progress, from the string due now
                harpAnchor = o + ((start - o) / cycle).rounded(.down) * cycle
                let n = max(1, seq.count)
                harpPos = Int(((start - harpAnchor) / (cycle / Double(n))).rounded(.up))
                if harpPos >= n { harpAnchor += cycle; harpPos = 0 }
            } else {
                harpAnchor = max(restartedAt ?? start, start)          // a restart: on its beat 1
                harpPos = 0
            }
            restartedAt = nil
            // the first string waits for the chord's other keys (they join it until it sounds)
            harpGatherUntil = max(harpAnchor, start) + Arpeggiator.harpGather * sampleRate
        }
        // a new chord comes in on the first beat at least 80 ms after its last key
        if nextPending && (harpSwapAt == nil || harpSeenVersion != nextVersion) {
            harpSeenVersion = nextVersion
            let ready = start + Arpeggiator.harpGatherChange * sampleRate
            harpSwapAt = harpAnchor + max(0, ((ready - harpAnchor) / beat - 1e-9).rounded(.up)) * beat
        }
        while true {
            if !seq.isEmpty && harpPos >= seq.count { harpAnchor += cycle; harpPos = 0; harpDelay = 0 }
            if nextPending, let at = harpSwapAt, at < end,
               seq.isEmpty || at <= harpAnchor + Double(harpPos) * cycle / Double(seq.count) + harpDelay {
                // As a harpist does: the hand changes chord on the beat, where it is, and carries on
                // in the same direction on the new chord's strings (same place in the cycle, so the
                // same register), keeping the even spread: the first new string is the one due at
                // or after the beat. The old chord's strings that are not in the new one are damped
                // as it sounds — no gap, no note played then corrected.
                var pcs: UInt16 = 0
                for n in nextSeq { pcs |= 1 << UInt16(n.note % 12) }
                harpDampMask = pcs
                harpDampPending = true
                swap(&seq, &nextSeq)
                nextPending = false
                harpSwapAt = nil
                // the cycle the beat falls in (the one just ended, when its last string has sounded)
                let base = at < harpAnchor ? harpAnchor - cycle : harpAnchor
                let count = max(1, seq.count)
                let p = Int(((at - base) / (cycle / Double(count)) - 1e-9).rounded(.up))
                if p >= count {
                    harpAnchor = base + cycle; harpPos = 0             // the next cycle's bass string
                } else {
                    harpAnchor = base
                    harpPos = max(0, p)
                }
                harpDelay = 0
            }
            guard !seq.isEmpty else { break }
            let n = seq.count
            let step = cycle / Double(n)
            var t = harpAnchor + Double(harpPos) * step + harpDelay
            if let g = harpGatherUntil { t = max(t, g) }
            if t < start - step {                                      // a hiccup: carry on from now
                harpAnchor += start - t
                t = start
            }
            if t >= end { break }
            flushOffs(before: t, start: start, send: send)
            if s.muted != true {
                let i = harpPos
                var pick = seq[i]
                // dynamics: swell on the way up, peak on the top string, fade on the way down
                let peak = max(1, (n + 2) / 2 - 1)
                let x = i <= peak ? Double(i) / Double(peak) : Double(n - i) / Double(max(1, n - peak))
                let touch = i == 0 ? 1 : 0.95 + 0.1 * harpRandom()
                // the keys' velocity only colours it (a harpist's sweep keeps an even level):
                // 127 → 94, 40 → 68; a gentle swell of a quarter towards the top
                let level = 80 + (Double(pick.vel) - 80) * 0.3
                // the beat is felt: the string nearest each beat a little stronger, the downbeat more
                let phase = Double(i) * step / beat
                let nearBeat = abs(phase - phase.rounded()) * beat < step / 2
                let accent = !nearBeat ? 1 : (Int(phase.rounded()) % 4 == 0 ? 1.12 : 1.08)
                // a hand's first string (the thumb) a hair stronger
                let thumb = harpFingers == 0 ? 1.04 : 1
                pick.vel = UInt8(max(1, min(127, (level * (0.75 + 0.25 * x) * touch * accent * thumb).rounded())))
                let offset = max(0, Int(t - start))
                if harpDampPending {
                    harpDampPending = false
                    // the old chord's strings foreign to the new one, and its bass strings (the left
                // hand damps the bass on a change of harmony, the new bass comes on the downbeat)
                for m in 0..<128 where sounding[m] && (harpDampMask & (1 << UInt16(m % 12)) == 0
                                                       || m < Int(Arpeggiator.harpHandSplit)) {
                        send(0x80, UInt8(m), 0, offset)
                        sounding[m] = false
                        pendingOffs.removeAll { Int($0.note) == m }
                    }
                }
                if sounding[Int(pick.note)] {
                    send(0x80, pick.note, 0, offset)
                    pendingOffs.removeAll { $0.note == pick.note }
                }
                send(0x90, pick.note, pick.vel, offset)
                sounding[Int(pick.note)] = true
                // strings keep ringing under the next ones (GATE 100 % = 8 steps of RATE around C4),
                // longer in the bass, shorter in the treble, as on a harp: ×2 at C2, ×½ at C6
                let register = min(2, max(0.5, pow(2, (60 - Double(pick.note)) / 24)))
                pendingOffs.append((time: t + s.gate * Arpeggiator.harpRingSteps * rateBeats * beat * register, note: pick.note))
            }
            harpPos += 1
            harpGatherUntil = nil
            // two hands: the left hand below C4, the right hand from it. Each string but the bass a
            // hair late (0–4 ms, a finger); a hand taking over 3 ms more, and a hand moving on after
            // four strings (a harpist plays with four fingers) 2 ms more.
            if harpPos < n {
                let prev = seq[harpPos - 1].note, next = seq[harpPos].note
                let handChange = (prev < Arpeggiator.harpHandSplit) != (next < Arpeggiator.harpHandSplit)
                harpFingers = handChange ? 0 : (harpFingers + 1) % 4
                let move = handChange ? 0.003 : (harpFingers == 0 ? 0.002 : 0)
                harpDelay = (harpRandom() * 0.004 + move) * sampleRate
            } else {
                harpDelay = 0
                harpFingers = 0
            }
            stepIndex = harpPos
        }
    }

    /// Length of a HARP cycle in beats: 1, 2 or 4 bars, the nearest to a C major chord spread over
    /// OCT octaves at RATE (so RATE still sets the pace; the strings then fill the bars evenly).
    static func harpCycleBeats(rateBeats: Double, octaves: Int) -> Double {
        let natural = Double(6 * min(max(octaves, 1), 4) + 2) * rateBeats
        var best = 4.0
        for b in [8.0, 16.0] where abs(Foundation.log(b / natural)) < abs(Foundation.log(best / natural)) { best = b }
        return best
    }

    private func harpRandom() -> Double {
        harpRand ^= harpRand << 13
        harpRand ^= harpRand >> 17
        harpRand ^= harpRand << 5
        return Double(harpRand) / Double(UInt32.max)
    }

    /// Called under the lock, off the render thread, whenever the held notes or the settings change.
    private func rebuildSequence() {
        let new = Arpeggiator.sequence(s.latch ? latched : held, mode: s.mode, octaves: s.octaves)
        // HARP: a chord played while the arpeggio sweeps comes in on the next beat (render thread)
        // instead of at once, in the middle of a string's step. Until the first string sounds,
        // the keys of a starting chord (never quite together) join it at once.
        if s.mode == .harp && running && harpGatherUntil == nil && !seq.isEmpty && !new.isEmpty {
            nextSeq = new
            nextPending = true
            nextVersion &+= 1
        } else {
            seq = new
            nextSeq = []
            nextPending = false
        }
    }

    /// The notes an arpeggio mode plays in turn (CHORD plays the held notes together instead).
    static func sequence(_ active: [(note: UInt8, vel: UInt8)], mode: Mode, octaves: Int) -> [(note: UInt8, vel: UInt8)] {
        let s = (mode: mode, octaves: min(max(octaves, 1), 4))
        if s.mode == .chord { return [] }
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
        var root = Int(low.note)
        let pcs = Set(active.map { (Int($0.note) - root + 120) % 12 })
        let vel = UInt8(active.map { Int($0.vel) }.max() ?? 100)
        // a concert harp's strings: C1 to G7 — a chord below is taken up an octave, strings above are left out
        while root < harpLowest { root += 12 }
        guard root <= harpHighest else { return [] }
        let top = min(harpHighest, root + 12 * max(1, octaves))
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
        for p in pendingOffs where p.time <= t {
            send(0x80, p.note, 0, max(0, Int(p.time - start)))
            sounding[Int(p.note)] = false
        }
        pendingOffs.removeAll { $0.time <= t }        // in place: no allocation
    }

    static let timebase: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom) / 1e9
    }()
    private func hostSeconds(_ t: UInt64) -> Double { Double(t) * Arpeggiator.timebase }
}
