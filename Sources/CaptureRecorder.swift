import AVFoundation
import Accelerate
import os

/// CAPTURE — AU Rack always keeps the last 2 minutes of what is played, in memory, invisibly.
/// One click (or ⌘K) turns them into files, all on the same sample-exact time window:
///   Instrument          raw synth output, before the effects chain (no DRUMS)
///   Instrument + FX     after the effects chain and the make-up gain (no DRUMS)
///   Mix                 everything heard (instrument + FX + DRUMS), before MASTER and the limiter
///   MIDI ARP            what the instrument received (arpeggiator output, CC, pitch bend…)
///   MIDI played         what was played on the keyboard (before the arpeggiator)
///
/// Real time: the rings are allocated off the audio thread (calloc: pages are only touched as
/// they fill). The render thread only copies samples and bumps counters; it never waits (trylock).
/// Timeline: a frame counter driven by the output unit, continuous across engine restarts.
final class CaptureRecorder {
    static let seconds = 120.0
    /// Extra ring length: a capture waiting for a reverb tail (up to 15 s) still finds the 2 minutes
    /// that preceded ⌘K, and the render thread may go on writing while the main thread copies.
    static let margin = 20.0
    /// Never read closer than this to the write head's lap (what the render thread writes meanwhile).
    static let safety = 2.0

    enum Track: String, CaseIterable {
        case instrument, instrumentFX, drums, mix, midiArp, midiPlayed
        var menuTitle: String {
            switch self {
            case .instrument: return L("Instrument only")
            case .instrumentFX: return L("Instrument + effects")
            case .drums: return "Drums"
            case .mix: return L("Main output")
            case .midiArp: return L("MIDI (after the ARP)")
            case .midiPlayed: return L("MIDI (played, before the ARP)")
            }
        }
        var fileLabel: String {
            switch self {
            case .instrument: return L("Instrument")
            case .instrumentFX: return L("Instrument + FX")
            case .drums: return "Drums"
            case .mix: return "Mix"
            case .midiArp: return "MIDI ARP"
            case .midiPlayed: return L("MIDI played")
            }
        }
        var isMIDI: Bool { self == .midiArp || self == .midiPlayed }
    }

    /// Musical position of the ARP / DRUMS bar grid at a point of the timeline (beat 0 = a downbeat).
    struct GridPoint: Equatable { var frame: Int; var beat: Double; var bpm: Double }

    struct MIDIEvent: Equatable {
        var frame: Int          // position on the capture timeline (-1: not stamped yet)
        var status: UInt8, d1: UInt8, d2: UInt8
        var length: UInt8
    }

    // MARK: Rings

    /// Stereo float ring, written only by the render thread.
    struct AudioRing {
        var l: UnsafeMutablePointer<Float>
        var r: UnsafeMutablePointer<Float>
        let capacity: Int
        init(capacity: Int) {
            self.capacity = max(capacity, 1)
            l = calloc(self.capacity, MemoryLayout<Float>.size)!.assumingMemoryBound(to: Float.self)
            r = calloc(self.capacity, MemoryLayout<Float>.size)!.assumingMemoryBound(to: Float.self)
        }
        func free() { Foundation.free(l); Foundation.free(r) }

        func write(at pos: Int, _ abl: UnsafeMutablePointer<AudioBufferList>?, frames: Int) {
            guard let abl else { zero(at: pos, frames: frames); return }
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            guard bufs.count > 0, let d0 = bufs[0].mData?.assumingMemoryBound(to: Float.self) else {
                zero(at: pos, frames: frames); return
            }
            let d1 = bufs.count > 1 ? (bufs[1].mData?.assumingMemoryBound(to: Float.self) ?? d0) : d0
            copyIn(d0, d1, at: pos, frames: frames)
        }

        func copyIn(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, at pos: Int, frames: Int) {
            var done = 0
            while done < frames {
                let i = (pos + done) % capacity
                let n = min(frames - done, capacity - i)
                (l + i).update(from: a + done, count: n)
                (r + i).update(from: b + done, count: n)
                done += n
            }
        }

        func zero(at pos: Int, frames: Int) {
            var done = 0
            while done < frames {
                let i = (pos + done) % capacity
                let n = min(frames - done, capacity - i)
                (l + i).update(repeating: 0, count: n)
                (r + i).update(repeating: 0, count: n)
                done += n
            }
        }

        /// Frames [start, start + count) of the timeline (count ≤ capacity).
        func read(from start: Int, count: Int) -> (l: [Float], r: [Float]) {
            var outL = [Float](repeating: 0, count: count), outR = [Float](repeating: 0, count: count)
            outL.withUnsafeMutableBufferPointer { ol in
                outR.withUnsafeMutableBufferPointer { orr in
                    var done = 0
                    while done < count {
                        let i = (start + done) % capacity
                        let n = min(count - done, capacity - i)
                        (ol.baseAddress! + done).update(from: l + i, count: n)
                        (orr.baseAddress! + done).update(from: r + i, count: n)
                        done += n
                    }
                }
            }
            return (outL, outR)
        }
    }

    /// MIDI event ring (shared: guarded by `lock`, except `stage`, render thread only).
    struct EventRing {
        let buf: UnsafeMutablePointer<MIDIEvent>
        let capacity: Int
        var count = 0           // events ever written
        var stamped = 0         // events [0, stamped) have a frame
        init(capacity: Int) {
            self.capacity = capacity
            buf = .allocate(capacity: capacity)
            buf.initialize(repeating: MIDIEvent(frame: -1, status: 0, d1: 0, d2: 0, length: 0), count: capacity)
        }
        func free() { buf.deinitialize(count: capacity); buf.deallocate() }
        mutating func append(_ e: MIDIEvent) {
            buf[count % capacity] = e
            count += 1
        }
        mutating func stamp(_ frame: Int) {
            while stamped < count {
                if count - stamped <= capacity { buf[stamped % capacity].frame = frame }
                stamped += 1
            }
        }
        /// Stamped events at or after `from`, oldest first.
        func events(from: Int, to: Int) -> [MIDIEvent] {
            var out: [MIDIEvent] = []
            let first = max(0, stamped - capacity)
            for k in first..<stamped {
                let e = buf[k % capacity]
                if e.frame >= from && e.frame < to { out.append(e) }
            }
            return out
        }
    }

    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()

    private(set) var sampleRate: Double = 0
    private var inst: AudioRing, fx: AudioRing, drums: AudioRing
    // shared (lock)
    private var publishedTotal = 0
    // 131 072 events each (2 MB): 2 minutes of a keyboard streaming aftertouch and mod wheel
    // (several hundred events a second) still fit — the oldest MIDI of the window is not lost
    static let eventCapacity = 131_072
    private var played = EventRing(capacity: CaptureRecorder.eventCapacity)
    private var direct = EventRing(capacity: CaptureRecorder.eventCapacity)
    private var arpEvents = EventRing(capacity: CaptureRecorder.eventCapacity)
    // render thread only
    private var renderTotal = 0
    private var cycleStart = 0
    private var wroteInst = false, wroteFX = false, wroteDrums = false
    private let gridPoints: UnsafeMutablePointer<GridPoint>
    private let gridCapacity = 4096
    private var gridCount = 0               // render thread
    private var lastGrid: GridPoint?        // render thread
    private var publishedGrid = 0           // lock
    private let stage: UnsafeMutablePointer<MIDIEvent>
    private let stageCapacity = 4096
    private var stageCount = 0

    init(sampleRate: Double = 48_000) {
        let cap = CaptureRecorder.capacity(for: sampleRate)
        inst = AudioRing(capacity: cap); fx = AudioRing(capacity: cap); drums = AudioRing(capacity: cap)
        self.sampleRate = sampleRate
        gridPoints = .allocate(capacity: gridCapacity)
        gridPoints.initialize(repeating: GridPoint(frame: 0, beat: 0, bpm: 120), count: gridCapacity)
        stage = .allocate(capacity: stageCapacity)
        stage.initialize(repeating: MIDIEvent(frame: -1, status: 0, d1: 0, d2: 0, length: 0), count: stageCapacity)
    }

    deinit {
        inst.free(); fx.free(); drums.free()
        played.free(); direct.free(); arpEvents.free()
        stage.deinitialize(count: stageCapacity); stage.deallocate()
        gridPoints.deinitialize(count: gridCapacity); gridPoints.deallocate()
        lock.deinitialize(count: 1); lock.deallocate()
    }

    static func capacity(for sampleRate: Double) -> Int { Int((seconds + margin) * sampleRate) }

    /// Engine stopped (rewire): new rings when the rate changes — the timeline starts over.
    func prepare(sampleRate sr: Double) {
        guard sr > 0, sr != sampleRate else { return }
        inst.free(); fx.free(); drums.free()
        let cap = CaptureRecorder.capacity(for: sr)
        inst = AudioRing(capacity: cap); fx = AudioRing(capacity: cap); drums = AudioRing(capacity: cap)
        os_unfair_lock_lock(lock)
        sampleRate = sr
        renderTotal = 0; cycleStart = 0; publishedTotal = 0; stageCount = 0
        gridCount = 0; publishedGrid = 0; lastGrid = nil
        played.count = 0; played.stamped = 0
        direct.count = 0; direct.stamped = 0
        arpEvents.count = 0; arpEvents.stamped = 0
        os_unfair_lock_unlock(lock)
    }

    // MARK: Render thread

    /// Output unit, before the graph renders: start of a cycle on the timeline.
    func cycleBegin() {
        cycleStart = renderTotal
        wroteInst = false; wroteFX = false; wroteDrums = false
    }

    func writeInstrument(_ abl: UnsafeMutablePointer<AudioBufferList>?, frames: Int, silent: Bool) {
        inst.write(at: cycleStart, silent ? nil : abl, frames: frames); wroteInst = true
    }
    func writeFX(_ abl: UnsafeMutablePointer<AudioBufferList>?, frames: Int, silent: Bool) {
        fx.write(at: cycleStart, silent ? nil : abl, frames: frames); wroteFX = true
    }
    func writeDrums(_ abl: UnsafeMutablePointer<AudioBufferList>?, frames: Int, silent: Bool) {
        drums.write(at: cycleStart, silent ? nil : abl, frames: frames); wroteDrums = true
    }

    /// Bar grid at the start of this cycle (from the instrument's pre-render). Only kept when it
    /// does not follow from the previous point (tempo change, grid restarted).
    func gridAt(beat: Double, bpm: Double) {
        let f = cycleStart
        if let g = lastGrid, abs(g.bpm - bpm) < 1e-9 {
            let expected = g.beat + Double(f - g.frame) * bpm / 60 / sampleRate
            if abs(expected - beat) < 1e-4 { return }
        }
        let p = GridPoint(frame: f, beat: beat, bpm: bpm)
        gridPoints[gridCount % gridCapacity] = p
        gridCount += 1
        lastGrid = p
    }

    /// A note the arpeggiator (or the instrument's own pre-render) sends at `offset` in this cycle.
    func arpEvent(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, offset: Int) {
        guard stageCount < stageCapacity else { return }
        stage[stageCount] = MIDIEvent(frame: cycleStart + max(0, offset), status: status, d1: d1, d2: d2, length: 3)
        stageCount += 1
    }

    /// Output unit, after the graph rendered: nodes that did not render (no instrument…) are
    /// silence; the cycle is published; MIDI received meanwhile is placed at the next cycle start,
    /// where the instrument plays it.
    func cycleEnd(frames: Int) {
        if !wroteInst { inst.zero(at: cycleStart, frames: frames) }
        if !wroteFX { fx.zero(at: cycleStart, frames: frames) }
        if !wroteDrums { drums.zero(at: cycleStart, frames: frames) }
        renderTotal = cycleStart + frames
        guard os_unfair_lock_trylock(lock) else { return }      // published next cycle
        publishedTotal = renderTotal
        publishedGrid = gridCount
        for k in 0..<stageCount { arpEvents.append(stage[k]) }
        arpEvents.stamped = arpEvents.count
        stageCount = 0
        played.stamp(renderTotal)
        direct.stamp(renderTotal)
        os_unfair_lock_unlock(lock)
    }

    // MARK: MIDI / main threads

    /// Played on the keyboard (MIDI input or computer keyboard), before the arpeggiator.
    func recordPlayed(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, length: Int) {
        os_unfair_lock_lock(lock)
        played.append(MIDIEvent(frame: -1, status: status, d1: d1, d2: d2, length: UInt8(length)))
        if status & 0xF0 == 0x90 && d2 > 0 { lastNoteOnAt = publishedTotal }
        os_unfair_lock_unlock(lock)
    }

    /// Timeline position of the last note played (a capture waiting for a tail stops there).
    private var lastNoteOnAt = 0
    var lastNoteOn: Int { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return lastNoteOnAt }
    var position: Int { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return publishedTotal }

    /// Peak of "Instrument + FX" over its last `frames` (what still rings: a reverb tail).
    func tailPeak(frames: Int) -> Float {
        os_unfair_lock_lock(lock)
        let total = publishedTotal
        os_unfair_lock_unlock(lock)
        let n = min(frames, total)
        guard n > 0 else { return 0 }
        let a = fx.read(from: total - n, count: n)
        var m: Float = 0
        for i in 0..<n { m = max(m, abs(a.l[i]), abs(a.r[i])) }
        return m
    }

    /// "Instrument + FX" recorded since `from` (at most `maxFrames`, the newest), for the MAKE-UP advice.
    func fxSince(_ from: Int, maxFrames: Int) -> (l: [Float], r: [Float], end: Int)? {
        os_unfair_lock_lock(lock)
        let total = publishedTotal
        os_unfair_lock_unlock(lock)
        let start = max(from, total - maxFrames, 0)
        guard total > start else { return nil }
        let a = fx.read(from: start, count: total - start)
        return (a.l, a.r, total)
    }

    /// "Instrument + FX" audible over the last half second (above the noise floor of the last 10 s).
    func isSounding() -> Bool {
        guard sampleRate > 0 else { return false }
        return tailPeak(frames: Int(0.5 * sampleRate)) > max(tailGate(), 0.001)
    }

    /// Silence threshold for the tail wait, from the last 10 s of "Instrument + FX" (cheap: no full copy).
    func tailGate() -> Float {
        os_unfair_lock_lock(lock)
        let total = publishedTotal, sr = sampleRate
        os_unfair_lock_unlock(lock)
        let n = min(total, Int(10 * sr))
        guard n > 0 else { return CaptureRecorder.silence }
        return CaptureRecorder.noiseGate(fx.read(from: total - n, count: n))
    }

    /// Sent straight to the instrument (not by the arpeggiator).
    func recordDirect(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, length: Int) {
        os_unfair_lock_lock(lock)
        direct.append(MIDIEvent(frame: -1, status: status, d1: d1, d2: d2, length: UInt8(length)))
        os_unfair_lock_unlock(lock)
    }

    // MARK: Capture

    struct Snapshot {
        let sampleRate: Double
        let frames: Int
        var instrument: (l: [Float], r: [Float])?
        var instrumentFX: (l: [Float], r: [Float])?
        var drums: (l: [Float], r: [Float])?
        var mix: (l: [Float], r: [Float])?
        var midiArp: [MIDIEvent] = []     // frames relative to the window start
        var midiPlayed: [MIDIEvent] = []
        var grid: [GridPoint] = []        // frames relative to the window start
        /// Where the arpeggiator played notes (relative frames): none in the kept part → "MIDI ARP"
        /// would be "MIDI played" again.
        var arpNotes: [Int] = []
        var arpPlayed: Bool { !arpNotes.isEmpty }
        /// Raw instrument, always copied: where the playing stops and starts again (last phrase).
        var dry: (l: [Float], r: [Float])?

        func audio(_ t: Track) -> (l: [Float], r: [Float])? {
            switch t {
            case .instrument: return instrument
            case .instrumentFX: return instrumentFX
            case .drums: return drums
            case .mix: return mix
            default: return nil
            }
        }
    }

    /// The last 2 minutes (or less), copied now on the calling thread. Nil if nothing was rendered.
    /// `fxLatency`: latency of the effects chain (frames) — the "Instrument + FX" signal comes out
    /// that much later than the instrument; it is read that much later so every stem lines up
    /// (the end, not rendered yet, is silence).
    /// `endAt`: stop the window there (a note played while waiting for a reverb tail is left out).
    /// `from`: start the window there (⌘K's moment minus 2 minutes, when the capture waited for a tail).
    func snapshot(_ tracks: Set<Track>, fxLatency: Int = 0, from: Int? = nil, endAt: Int? = nil) -> Snapshot? {
        os_unfair_lock_lock(lock)
        let total = min(publishedTotal, endAt ?? .max)
        let sr = sampleRate
        // the oldest frame still intact in the rings, with room for what is written while copying
        let oldest = max(0, publishedTotal - inst.capacity + Int(CaptureRecorder.safety * sr))
        let start = max(min(from ?? (total - Int(CaptureRecorder.seconds * sr)), total), oldest, 0)
        let n = max(0, total - start)
        let arp = arpEvents.events(from: start, to: total)
        let dir = direct.events(from: start, to: total)
        let pl = played.events(from: start, to: total)
        var grid: [GridPoint] = []
        for k in max(0, publishedGrid - gridCapacity)..<publishedGrid {
            var g = gridPoints[k % gridCapacity]
            g.frame -= start
            grid.append(g)
        }
        os_unfair_lock_unlock(lock)
        guard n > 0 else { return nil }
        var s = Snapshot(sampleRate: sr, frames: n)
        s.grid = grid
        s.arpNotes = arp.filter { $0.status & 0xF0 == 0x90 && $0.d2 > 0 }.map { $0.frame - start }
        s.dry = inst.read(from: start, count: n)
        if tracks.contains(.instrument) { s.instrument = s.dry }
        var fxData: (l: [Float], r: [Float])?
        if tracks.contains(.instrumentFX) || tracks.contains(.mix) {
            func readFX(_ lag: Int) -> (l: [Float], r: [Float]) {
                let lat = min(max(lag, 0), n)
                var a = fx.read(from: start + lat, count: n - lat)
                if lat > 0 { a.l += [Float](repeating: 0, count: lat); a.r += [Float](repeating: 0, count: lat) }
                return a
            }
            var a = readFX(fxLatency)
            // Latency some plugins do not report: measured on the signal itself (the effects'
            // output against the raw instrument), then removed too.
            if let d = s.dry {
                let extra = CaptureRecorder.residualLag(dry: d, fx: a, maxLag: Int(0.05 * sr))
                if extra > 0 { a = readFX(fxLatency + extra) }
            }
            fxData = a
        }
        if tracks.contains(.instrumentFX) { s.instrumentFX = fxData }
        var drumData: (l: [Float], r: [Float])?
        if tracks.contains(.drums) || tracks.contains(.mix) {
            // played late by the instrument + effects latency (to sound with them): the effects'
            // part is removed like for "Instrument + FX" — the stems line up with "Instrument"
            let lat = min(max(fxLatency, 0), n)
            var d = drums.read(from: start + lat, count: n - lat)
            if lat > 0 { d.l += [Float](repeating: 0, count: lat); d.r += [Float](repeating: 0, count: lat) }
            drumData = d
        }
        s.drums = drumData                 // also kept for "Mix": tells whether the drums played at all
        if tracks.contains(.mix), var m = fxData, let d = drumData {
            for i in 0..<n { m.l[i] += d.l[i]; m.r[i] += d.r[i] }
            s.mix = m
        }
        func rel(_ e: [MIDIEvent]) -> [MIDIEvent] { e.map { var x = $0; x.frame -= start; return x } }
        if tracks.contains(.midiArp) {
            // stable merge: direct (CC, notes when the ARP is off) + arpeggiator notes
            s.midiArp = rel((dir + arp).enumerated().sorted { ($0.element.frame, $0.offset) < ($1.element.frame, $1.offset) }.map { $0.element })
        }
        if tracks.contains(.midiPlayed) { s.midiPlayed = rel(pl) }
        return s
    }

    // MARK: Files

    static var folder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AU Rack", isDirectory: true)
            .appendingPathComponent("Captures", isDirectory: true)
    }

    /// Below −100 dBFS: silence (plugins' denormal-level noise, the last tail of a reverb).
    static let silence: Float = 1e-5

    static func isSilent(_ a: (l: [Float], r: [Float])) -> Bool { firstSound(a) == nil }

    /// Where silence ends for this signal: −100 dBFS, or just above its own noise floor when it has
    /// one (amp hiss, hum, tape noise of an emulation — made louder by the make-up): 4 × (+12 dB)
    /// the level that 10 % of its 20 ms blocks stay under — when that level is a noise floor
    /// (under −60 dBFS), not soft playing.
    static func noiseGate(_ a: (l: [Float], r: [Float])) -> Float {
        let n = min(a.l.count, a.r.count), block = 1024
        guard n >= block * 10 else { return silence }
        var peaks: [Float] = []
        peaks.reserveCapacity(n / block)
        var k = 0
        while k + block <= n {
            var m: Float = 0
            for i in k..<(k + block) { m = max(m, abs(a.l[i]), abs(a.r[i])) }
            peaks.append(m)
            k += block
        }
        peaks.sort()
        let floor = peaks[peaks.count / 10]
        // from −60 dBFS up, this "floor" is music (soft playing without a pause), not noise
        guard floor < 0.001 else { return silence }
        return max(silence, floor * 4)
    }

    static func firstSound(_ a: (l: [Float], r: [Float]), from: Int = 0, gate: Float? = nil) -> Int? {
        guard from < a.l.count else { return nil }
        let g = gate ?? noiseGate(a)
        let i = a.l[from...].firstIndex { abs($0) > g }, j = a.r[from...].firstIndex { abs($0) > g }
        switch (i, j) {
        case let (x?, y?): return min(x, y)
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return nil
        }
    }

    /// Leading and trailing silence cut, to the sample: every track starts at the first sound of ANY
    /// kept track (first sample above −100 dBFS, or first note played) and ends after the last one
    /// (last sample above −100 dBFS — reverb tails included —, or last MIDI event): the files stay
    /// aligned with each other.
    /// Controllers sent before that point (sustain pedal already down, mod wheel…) are kept at 0.
    ///
    /// `onBar`: start on beat 1 of the bar of that first sound and end on the next beat 1 after the
    /// last one, on the ARP / DRUMS grid — whole bars: drop the files at bar 1 in a DAW at the same
    /// tempo, they sit on the grid and loop. Outside the 2 minutes kept, silence fills up to the bar.
    static func trimmed(_ s: Snapshot, tracks: [Track], onBar: Bool = false, bpm: Double = 120) -> Snapshot {
        // LAST PHRASE: after a pause of more than 3 beats (instrument silent, no note played —
        // the DRUMS do not count), the capture starts at the first note after it.
        let from = lastPhraseStart(s, gap: Int(3 * 60 / max(bpm, 1) * s.sampleRate))
        var starts: [Int] = [], ends: [Int] = []
        for t in tracks {
            switch t {
            case .instrument, .instrumentFX, .drums, .mix:
                if let a = s.audio(t) {
                    let g = noiseGate(a)                                  // once per track
                    if let i = firstSound(a, from: from, gate: g), let j = lastSound(a, gate: g) { starts.append(i); ends.append(j + 1) }
                }
            case .midiArp, .midiPlayed:
                let ev = t == .midiArp ? s.midiArp : s.midiPlayed
                if let e = ev.first(where: { $0.frame >= from && $0.status & 0xF0 == 0x90 && $0.d2 > 0 }) { starts.append(e.frame) }
                // notes only: AU Rack's own controller housekeeping (session reload, effects moved…)
                // must not stretch the file
                if let e = ev.last(where: { $0.status & 0xF0 == 0x80 || $0.status & 0xF0 == 0x90 }) { ends.append(e.frame + 1) }
            }
        }
        guard var start = starts.min(), var end = ends.max(), end > start else { return s }
        if onBar {
            if let bar = downbeat(before: start, grid: s.grid, sampleRate: s.sampleRate) { start = bar }
            if let bar = downbeat(atOrAfter: end, grid: s.grid, sampleRate: s.sampleRate) { end = bar }
        }
        guard start != 0 || end != s.frames else { return s }
        var out = Snapshot(sampleRate: s.sampleRate, frames: end - start)
        /// [start, end) of the timeline; silence where it lies outside the 2 minutes kept.
        func cut(_ a: (l: [Float], r: [Float])?) -> (l: [Float], r: [Float])? {
            a.map {
                func slice(_ x: [Float]) -> [Float] {
                    let lo = max(start, 0), hi = min(end, x.count)
                    return [Float](repeating: 0, count: max(0, -start)) + (lo < hi ? Array(x[lo..<hi]) : [])
                        + [Float](repeating: 0, count: max(0, end - max(x.count, start)))
                }
                return (slice($0.l), slice($0.r))
            }
        }
        out.instrument = cut(s.instrument)
        out.instrumentFX = cut(s.instrumentFX)
        out.drums = cut(s.drums)
        out.mix = cut(s.mix)
        func shift(_ ev: [MIDIEvent]) -> [MIDIEvent] {
            ev.compactMap { e in
                var x = e
                if x.frame >= end { return nil }
                if x.frame >= start { x.frame -= start; return x }
                let kind = e.status & 0xF0
                if kind == 0x80 || kind == 0x90 { return nil }      // notes before the start: gone
                x.frame = 0                                          // controllers: their state at the start
                return x
            }
        }
        out.midiArp = shift(s.midiArp)
        out.midiPlayed = shift(s.midiPlayed)
        out.grid = s.grid.map { var g = $0; g.frame -= start; return g }
        out.arpNotes = s.arpNotes.filter { $0 >= start && $0 < end }.map { $0 - start }
        return out
    }

    /// Where the last phrase starts: the first sound of the instrument (or note-on) after the last
    /// pause longer than `gap` frames. 0 when there is no such pause (or no instrument signal).
    static func lastPhraseStart(_ s: Snapshot, gap: Int) -> Int {
        guard gap > 0 else { return 0 }
        let n = s.frames
        var active = [Bool](repeating: false, count: n)
        if let d = s.dry {
            let g = noiseGate(d)
            for i in 0..<min(n, d.l.count) where abs(d.l[i]) > g || abs(d.r[i]) > g { active[i] = true }
        }
        for e in s.midiPlayed + s.midiArp where e.status & 0xF0 == 0x90 && e.d2 > 0 && e.frame >= 0 && e.frame < n {
            active[e.frame] = true
        }
        var last = -1, phrase = 0
        for i in 0..<n where active[i] {
            if last >= 0 && i - last - 1 > gap { phrase = i }
            last = i
        }
        return phrase
    }

    /// How much later than `dry` the same sound comes out in `fx` (0…maxLag frames), found by
    /// cross-correlation on 2 s of playing. 0 when nothing clear stands out (normalised peak < 0.5).
    static func residualLag(dry: (l: [Float], r: [Float]), fx: (l: [Float], r: [Float]), maxLag: Int) -> Int {
        let n = min(dry.l.count, fx.l.count)
        guard maxLag > 0, let from = firstSound(dry) else { return 0 }
        let len = min(Int(2 * Double(maxLag) / 0.05), n - from - maxLag)     // ≈ 2 s
        guard len >= 4096 else { return 0 }
        var x = [Float](repeating: 0, count: len), y = [Float](repeating: 0, count: len + maxLag)
        for i in 0..<len { x[i] = dry.l[from + i] + dry.r[from + i] }
        for i in 0..<(len + maxLag) { y[i] = fx.l[from + i] + fx.r[from + i] }
        var c = [Float](repeating: 0, count: maxLag + 1)
        vDSP_conv(y, 1, x, 1, &c, 1, vDSP_Length(maxLag + 1), vDSP_Length(len))
        var ex: Float = 0
        vDSP_svesq(x, 1, &ex, vDSP_Length(len))
        var ey: Float = 0
        vDSP_svesq(y, 1, &ey, vDSP_Length(len))                       // energy of y[lag ..< lag+len]
        var best = 0, bestV: Float = -1
        for lag in 0...maxLag {
            if lag > 0 { ey += y[lag + len - 1] * y[lag + len - 1] - y[lag - 1] * y[lag - 1] }
            let v = c[lag] / max(sqrtf(ex * max(ey, 0)), 1e-20)
            if v > bestV { bestV = v; best = lag }
        }
        return bestV >= 0.5 ? best : 0
    }

    static func lastSound(_ a: (l: [Float], r: [Float]), gate: Float? = nil) -> Int? {
        let g = gate ?? noiseGate(a)
        let i = a.l.lastIndex { abs($0) > g }, j = a.r.lastIndex { abs($0) > g }
        switch (i, j) {
        case let (x?, y?): return max(x, y)
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return nil
        }
    }

    private static func gridPoint(for frame: Int, _ grid: [GridPoint]) -> GridPoint? {
        guard let p = grid.last(where: { $0.frame <= frame }) ?? grid.first, p.bpm > 0 else { return nil }
        return p
    }

    /// Frame of beat 1 of the bar (4/4) holding `frame`, from the last grid point before it
    /// (or the first one after it). Nil when the grid is unknown.
    static func downbeat(before frame: Int, grid: [GridPoint], sampleRate: Double) -> Int? {
        guard let p = gridPoint(for: frame, grid) else { return nil }
        let framesPerBeat = sampleRate * 60 / p.bpm
        let beat = p.beat + Double(frame - p.frame) / framesPerBeat
        let barBeat = (beat / 4 + 1e-9).rounded(.down) * 4
        return frame - Int(((beat - barBeat) * framesPerBeat).rounded())
    }

    /// First beat 1 at or after `frame` (end of the bar where the music stops).
    static func downbeat(atOrAfter frame: Int, grid: [GridPoint], sampleRate: Double) -> Int? {
        guard let p = gridPoint(for: frame, grid) else { return nil }
        let framesPerBeat = sampleRate * 60 / p.bpm
        let beat = p.beat + Double(frame - p.frame) / framesPerBeat
        let barBeat = (beat / 4 - 1e-9).rounded(.up) * 4
        return frame + Int(((barBeat - beat) * framesPerBeat).rounded())
    }

    /// Writes the snapshot (background thread). Silent audio and empty MIDI are skipped.
    /// Returns the files written and their length in frames (after the leading silence is cut).
    static func write(_ snap: Snapshot, tracks: [Track], instrumentName: String, bpm: Double,
                      onBar: Bool = false, date: Date = Date()) throws -> (files: [URL], frames: Int) {
        let s = trimmed(snap, tracks: tracks, onBar: onBar, bpm: bpm)
        // the tempo the music was played at (grid), not the one showing at ⌘K
        let map = tempoMap(s.grid, frames: s.frames, fallback: bpm)
        let playedBPM = map[0].bpm
        let fm = FileManager.default
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let name = instrumentName.isEmpty ? "AU Rack" : instrumentName
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let tempo = playedBPM == playedBPM.rounded() ? String(format: "%.0f", playedBPM) : String(format: "%.1f", playedBPM)
        // one folder per capture (date · instrument · tempo); inside, short names that still say
        // which synth it is once dropped in a DAW
        let base = "\(df.string(from: date)) · \(clean) · \(tempo) BPM"
        var dir = folder.appendingPathComponent(base, isDirectory: true)
        var k = 2
        while fm.fileExists(atPath: dir.path) {                 // two captures in the same second
            dir = folder.appendingPathComponent("\(base) (\(k))", isDirectory: true); k += 1
        }
        var written: [URL] = []
        // No drums in the window: Mix = Instrument + FX, the same file twice — only the latter is written.
        let drumsSilent = s.drums.map(isSilent) ?? true
        for t in tracks {
            if t == .mix && drumsSilent && tracks.contains(.instrumentFX) { continue }
            // no arpeggio: MIDI ARP would be MIDI played again — only the latter is written
            if t == .midiArp && !s.arpPlayed && tracks.contains(.midiPlayed) { continue }
            let url = dir.appendingPathComponent("\(clean) · " + t.fileLabel + (t.isMIDI ? ".mid" : ".wav"))
            switch t {
            case .instrument, .instrumentFX, .drums, .mix:
                guard let a = s.audio(t), !isSilent(a) else { continue }
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try writeWAV(a, sampleRate: s.sampleRate, to: url)
                try addTempo(to: url, bpm: playedBPM, frames: a.l.count, sampleRate: s.sampleRate)
            case .midiArp, .midiPlayed:
                let ev = t == .midiArp ? s.midiArp : s.midiPlayed
                // no note played = nothing played: controller housekeeping alone (AU Rack resending the
                // pedal / pitch-bend state to a newly loaded instrument…) is not a capture
                guard ev.contains(where: { $0.status & 0xF0 == 0x90 && $0.d2 > 0 }) else { continue }
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try smf(ev, sampleRate: s.sampleRate, bpm: playedBPM, totalFrames: s.frames,
                        name: "\(clean) · \(t.fileLabel)", tempo: map).write(to: url)
            }
            written.append(url)
        }
        return (written, s.frames)
    }

    /// 32-bit float stereo WAV: never clips (the mix is taken before MASTER and the limiter).
    static func writeWAV(_ a: (l: [Float], r: [Float]), sampleRate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let chunk = 65_536
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(chunk)) else { return }
        var pos = 0
        while pos < a.l.count {
            let n = min(chunk, a.l.count - pos)
            a.l.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress! + pos, count: n) }
            a.r.withUnsafeBufferPointer { buf.floatChannelData![1].update(from: $0.baseAddress! + pos, count: n) }
            buf.frameLength = AVAudioFrameCount(n)
            try file.write(from: buf)
            pos += n
        }
    }

    /// Tempo inside the WAV: an "acid" chunk (tempo, 4/4, length in beats), read by most DAWs.
    static func addTempo(to url: URL, bpm: Double, frames: Int, sampleRate: Double) throws {
        let h = try FileHandle(forUpdating: url)
        defer { try? h.close() }
        h.seek(toFileOffset: 0)
        guard h.readData(ofLength: 4) == Data("RIFF".utf8) else { return }
        var chunk = Data("acid".utf8)
        func u32(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        func u16(_ v: UInt16) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
        func f32(_ v: Float) -> [UInt8] { withUnsafeBytes(of: v.bitPattern.littleEndian) { Array($0) } }
        let beats = UInt32(max(0, (Double(frames) / sampleRate * bpm / 60).rounded()))
        chunk.append(contentsOf: u32(24))
        chunk.append(contentsOf: u32(0))            // flags: a loop, no root note, not stretched
        chunk.append(contentsOf: u16(60))           // root note (unused)
        chunk.append(contentsOf: u16(0x8000))
        chunk.append(contentsOf: f32(0))
        chunk.append(contentsOf: u32(beats))
        chunk.append(contentsOf: u16(4))            // meter denominator
        chunk.append(contentsOf: u16(4))            // meter numerator
        chunk.append(contentsOf: f32(Float(bpm)))
        let end = h.seekToEndOfFile()
        h.write(chunk)
        h.seek(toFileOffset: 4)
        h.write(Data(u32(UInt32(end + UInt64(chunk.count) - 8))))
    }

    static let ppq = 960

    /// Standard MIDI File, type 0, 960 PPQ, tempo of the rack. Tick 0 = the first frame of the WAVs.
    /// Note-offs whose note-on is before the window are dropped; notes still held at the end are
    /// released there.
    /// The tempo map of a capture: the tempo at its first frame, then each change inside it (from the
    /// ARP / DRUMS grid points). `fallback` when the grid is unknown (no instrument).
    static func tempoMap(_ grid: [GridPoint], frames: Int, fallback: Double) -> [(frame: Int, bpm: Double)] {
        var map: [(frame: Int, bpm: Double)] = [(0, grid.last(where: { $0.frame <= 0 })?.bpm ?? grid.first?.bpm ?? fallback)]
        for g in grid where g.frame > 0 && g.frame < frames && abs(g.bpm - map[map.count - 1].bpm) > 1e-6 {
            map.append((g.frame, g.bpm))
        }
        return map
    }

    /// `tempo`: the capture's tempo map (tempo meta events where it changes, ticks follow it);
    /// nil = `bpm` all along.
    static func smf(_ events: [MIDIEvent], sampleRate: Double, bpm: Double, totalFrames: Int, name: String,
                    tempo: [(frame: Int, bpm: Double)]? = nil) -> Data {
        let map = (tempo?.isEmpty == false ? tempo! : [(frame: 0, bpm: bpm)])
        /// ticks at `f`, the tempo changing along the map
        func tickD(_ f: Int) -> Double {
            var t = 0.0
            for (k, seg) in map.enumerated() {
                let segEnd = k + 1 < map.count ? map[k + 1].frame : Int.max
                if f <= seg.frame { break }
                let span = Double(min(f, segEnd) - seg.frame)
                t += span * seg.bpm / 60 * Double(ppq) / sampleRate
            }
            return t
        }
        func tick(_ f: Int) -> Int { Int(tickD(f).rounded()) }
        var track = Data()
        var last = 0
        func varLen(_ v: Int) {
            var v = max(0, v)
            var bytes: [UInt8] = [UInt8(v & 0x7F)]
            v >>= 7
            while v > 0 { bytes.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            track.append(contentsOf: bytes)
        }
        func put(_ t: Int, _ bytes: [UInt8]) { varLen(t - last); last = t; track.append(contentsOf: bytes) }
        // track name, tempo, 4/4
        let nameBytes = Array(name.utf8.prefix(120))
        put(0, [0xFF, 0x03, UInt8(nameBytes.count)] + nameBytes)
        func tempoEvent(_ b: Double) -> [UInt8] {
            let us = Int((60_000_000 / max(b, 1)).rounded())
            return [0xFF, 0x51, 0x03, UInt8((us >> 16) & 0xFF), UInt8((us >> 8) & 0xFF), UInt8(us & 0xFF)]
        }
        put(0, tempoEvent(map[0].bpm))
        put(0, [0xFF, 0x58, 0x04, 4, 2, 24, 8])
        // tempo changes, merged in time order with the notes below
        var pendingTempo = Array(map.dropFirst())
        var on = Set<Int>()                      // channel << 7 | note
        // AU Rack's own housekeeping (All Notes Off on the 16 channels when the ARP switches, the
        // engine restarts…) is not music: channel-mode messages are left out, and so is anything on
        // a channel where no note was played — a DAW makes one track per channel.
        let noteChannels = Set(events.filter { $0.status & 0xF0 == 0x90 && $0.d2 > 0 }.map { $0.status & 0x0F })
        let events = events.filter { e in
            if e.status & 0xF0 == 0xB0 && e.d1 >= 120 { return false }
            return noteChannels.contains(e.status & 0x0F)
        }
        for e in events {
            while let p = pendingTempo.first, p.frame <= e.frame { put(tick(p.frame), tempoEvent(p.bpm)); pendingTempo.removeFirst() }
            let kind = e.status & 0xF0
            guard kind >= 0x80 && kind <= 0xE0 else { continue }
            let key = Int(e.status & 0x0F) << 7 | Int(e.d1 & 0x7F)
            let isOn = kind == 0x90 && e.d2 > 0
            let isOff = kind == 0x80 || (kind == 0x90 && e.d2 == 0)
            if isOff { guard on.remove(key) != nil else { continue } }
            if isOn {
                if on.contains(key) { put(tick(e.frame), [0x80 | (e.status & 0x0F), e.d1 & 0x7F, 0]) }   // retrigger
                on.insert(key)
            }
            let bytes: [UInt8] = (kind == 0xC0 || kind == 0xD0) ? [e.status, e.d1 & 0x7F] : [e.status, e.d1 & 0x7F, e.d2 & 0x7F]
            put(tick(e.frame), bytes)
        }
        for p in pendingTempo where p.frame < totalFrames { put(tick(p.frame), tempoEvent(p.bpm)) }
        let end = max(last, tick(totalFrames))
        for key in on.sorted() { put(end, [0x80 | UInt8(key >> 7), UInt8(key & 0x7F), 0]) }
        put(end, [0xFF, 0x2F, 0x00])
        var d = Data("MThd".utf8)
        d.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, UInt8(ppq >> 8), UInt8(ppq & 0xFF)])
        d.append(contentsOf: Array("MTrk".utf8))
        let len = track.count
        d.append(contentsOf: [UInt8((len >> 24) & 0xFF), UInt8((len >> 16) & 0xFF), UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)])
        d.append(track)
        return d
    }

    // MARK: Preferences

    private static let tracksKey = "capture.tracks"
    private static let barKey = "capture.startOnBar"

    /// Start the files on beat 1 of the bar (default) rather than on the first sound.
    static var startOnBar: Bool {
        get { UserDefaults.standard.object(forKey: barKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: barKey) }
    }

    /// 1.3 betas saved the tracks before "Drums" existed: it is switched on once.
    private static let migrated: Void = {
        let d = UserDefaults.standard
        guard var raw = d.stringArray(forKey: tracksKey), !d.bool(forKey: "capture.drumsOffered") else { return }
        raw.append(Track.drums.rawValue)
        d.set(raw, forKey: tracksKey)
        d.set(true, forKey: "capture.drumsOffered")
    }()

    static var selectedTracks: [Track] {
        get {
            _ = migrated
            guard let raw = UserDefaults.standard.stringArray(forKey: tracksKey) else { return Track.allCases }
            let t = Track.allCases.filter { raw.contains($0.rawValue) }
            return t.isEmpty ? Track.allCases : t
        }
        set { UserDefaults.standard.set(newValue.map { $0.rawValue }, forKey: tracksKey) }
    }
}

extension Notification.Name {
    /// A capture was written (the menu-bar icon shows it).
    static let auRackCaptured = Notification.Name("AURackCaptured")
}
