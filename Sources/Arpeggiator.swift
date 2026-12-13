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
    /// Notes to play in turn (arpeggio modes), rebuilt by `rebuildSequence()` whenever the held
    /// notes or the settings change — never on the render thread.
    private var seq: [(note: UInt8, vel: UInt8)] = []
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
                s.octaves = min(max(s.octaves, 1), 4)
                s.gate = min(max(s.gate, 0.05), 1)
                s.swing = min(max(s.swing, 0), 1)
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

    func reset() { withLock { held = []; latched = []; seq = []; allOffPending = true } }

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

    /// Every note played (MIDI input, computer keyboard), before `noteIn`. When the grid is waiting —
    /// or nothing has played for 2 bars (no DRUMS, no arpeggio, no key down) — this note becomes
    /// beat 1 (see `consumeRestart`). Returns true when the grid restarts on this note.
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
        if s.muted == true { if s.mode != .chord { seqIndex += 1 }; return }   // bypassed: keep counting, play nothing
        let offset = max(0, Int(time - start))
        // HARP: strings keep ringing under the next ones
        let off = s.mode == .harp ? time + s.gate * Arpeggiator.harpRingSteps * sps : time + s.gate * sps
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
        var pick = s.mode == .random ? seq[Int.random(in: 0..<seq.count)] : seq[i]
        if s.mode == .harp {
            // harp dynamics: swell on the way up, peak on the top string, fade on the way down
            let n = seq.count, peak = max(1, (n + 2) / 2 - 1)
            let x = i <= peak ? Double(i) / Double(peak) : Double(n - i) / Double(max(1, n - peak))
            pick.vel = UInt8(max(1, min(127, (Double(pick.vel) * (0.55 + 0.45 * x)).rounded())))
        }
        seqIndex += 1
        play(pick.note, pick.vel)
    }

    /// Called under the lock, off the render thread, whenever the held notes or the settings change.
    private func rebuildSequence() {
        seq = Arpeggiator.sequence(s.latch ? latched : held, mode: s.mode, octaves: s.octaves)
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
