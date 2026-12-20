// AU Rack — logic tests (no audio, no UI). Run: bash test.sh
import Foundation
import AVFoundation

// Quiet by default: one summary line, plus any failure with its section. `bash test.sh -v`: every check.
let verbose = CommandLine.arguments.contains("-v")
var failures = 0, passed = 0
var currentSection = "", sectionShown = false
func section(_ name: String) {
    currentSection = name; sectionShown = verbose
    if verbose { print(name) }
}
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1; if verbose { print("  ✓ \(what)") }; return }
    failures += 1
    if !sectionShown { print(currentSection); sectionShown = true }
    print("  ✗ \(what)  (line \(line))")
}
func notes(_ s: [(note: UInt8, vel: UInt8)]) -> [Int] { s.map { Int($0.note) } }
let cMaj: [(note: UInt8, vel: UInt8)] = [(60, 100), (64, 100), (67, 100)]   // C E G, played in that order

section("Arpeggio sequences")
check(notes(Arpeggiator.sequence(cMaj, mode: .up, octaves: 1)) == [60, 64, 67], "UP, 1 octave")
check(notes(Arpeggiator.sequence(cMaj, mode: .up, octaves: 2)) == [60, 64, 67, 72, 76, 79], "UP, 2 octaves")
check(notes(Arpeggiator.sequence(cMaj, mode: .down, octaves: 2)) == [79, 76, 72, 67, 64, 60], "DOWN, 2 octaves")
check(notes(Arpeggiator.sequence(cMaj, mode: .upDown, octaves: 1)) == [60, 64, 67, 64], "U/D: no repeated top or bottom note")
check(notes(Arpeggiator.sequence([(67, 90), (60, 90), (64, 90)], mode: .order, octaves: 1)) == [67, 60, 64], "ORD keeps the playing order")
check(Arpeggiator.sequence(cMaj, mode: .chord, octaves: 1).isEmpty, "CHORD has no sequence (plays the chord)")
check(notes(Arpeggiator.sequence([(120, 90)], mode: .up, octaves: 4)) == [120], "Octaves above MIDI 127 are dropped")

section("HARP")
let harp = notes(Arpeggiator.harpArpeggio([(48, 100), (52, 100), (55, 100)], octaves: 3))
check(harp == [48, 55, 60, 64, 67, 72, 76, 79, 84, 79, 76, 72, 67, 64, 60, 55],
      "C major, 3 octaves: open fifth in the bass, chord tones up, then back down")
check(notes(Arpeggiator.harpArpeggio([(48, 100), (52, 100)], octaves: 1)) == [48, 60], "C + E, 1 octave: root and octave (chord tones start from the octave)")
check(Arpeggiator.harpArpeggio([], octaves: 3).isEmpty, "no notes held: nothing")
let highHarp = notes(Arpeggiator.harpArpeggio([(96, 100), (100, 100), (103, 100)], octaves: 4))
check(highHarp.allSatisfy { $0 <= 103 } && highHarp.first == 96, "a concert harp's range: no string above G7 (\(highHarp))")
check(notes(Arpeggiator.harpArpeggio([(12, 100), (16, 100)], octaves: 1)).first == 24, "a chord below C1 is taken up an octave")

section("Settings")
var st = Arpeggiator.Settings()
st.rate = 1; st.octaves = 2; st.latch = false; st.swing = 0.5; st.gate = 0.9
st.select(.harp)
check(st.mode == .harp && st.rate == 4 && st.octaves == 4 && st.latch && st.swing == 0 && st.gate == 0.5,
      "entering HARP: 1/16T, 4 octaves, LATCH, no swing, RING at its default")
st.gate = 0.8                                                       // RING turned
st.select(.up)
check(st.mode == .up && st.rate == 1 && st.octaves == 2 && !st.latch && st.swing == 0.5 && st.gate == 0.9,
      "leaving HARP: previous RATE / OCT / LATCH / SWING / GATE back")
st.select(.harp)
check(st.gate == 0.8, "back in HARP: RING as it was left")
do {
    let a1 = Arpeggiator()
    var s1 = a1.settings; s1.enabled = true; s1.select(.harp); s1.octaves = 1; a1.settings = s1
    check(a1.settings.octaves == 2, "HARP: 2 octaves at least (1 asked, got \(a1.settings.octaves))")
}
st.select(.up)
var st2 = Arpeggiator.Settings(); st2.rate = 0
st2.select(.harp); st2.select(.chord)
check(st2.rate == 3, "leaving HARP for CHORD with a rate CHORD refuses: back to 1/16")

let old = #"{"enabled":true,"mode":3,"rate":2,"pattern":0,"octaves":2,"gate":0.5,"swing":0,"latch":true,"bpm":126}"#
if var dec = try? JSONDecoder().decode(Arpeggiator.Settings.self, from: Data(old.utf8)) {
    check(dec.mode == .random && dec.bpm == 126 && dec.beforeHarp == nil, "settings saved by 1.2.0 still load")
    dec.migrate()
    check(Arpeggiator.patterns[dec.pattern].name == "GATE1", "old pattern list (ALL) mapped to GATE1")
} else { check(false, "settings saved by 1.2.0 still load") }

section("Render (UP, 1/16, 120 BPM, 48 kHz)")
let arp = Arpeggiator()
var s = arp.settings; s.enabled = true; s.mode = .up; s.rate = 3; s.bpm = 120; s.gate = 0.5
arp.settings = s
for n in cMaj { _ = arp.noteIn(0x90, n.note, n.vel) }
var ons: [(note: Int, time: Int)] = []
var offs = 0
var t = 0
while t < 48_000 {                                   // one second in 512-frame buffers
    arp.render(sampleTime: Double(t), hostTime: mach_absolute_time(), frames: 512, sampleRate: 48_000) { st, d1, d2, off in
        if st & 0xF0 == 0x90 && d2 > 0 { ons.append((Int(d1), t + off)) } else if st & 0xF0 == 0x80 { offs += 1 }
    }
    t += 512
}
ons = ons.filter { $0.time < 48_000 }               // the last buffer runs past 1 s (48 128): the step at 48 000 is the next second's
check(ons.count == 8, "8 steps in one second (got \(ons.count))")
check(Array(ons.map { $0.note }.prefix(6)) == [60, 64, 67, 60, 64, 67], "notes in UP order")
check(ons.enumerated().allSatisfy { $0.element.time == $0.offset * 6000 }, "each step exactly 6000 samples apart")
check(offs >= 7, "each note released (gate 50 %)")

section("HARP: a new chord on the next beat, as a harpist plays it")
do {
    let h = Arpeggiator()
    var hs = h.settings; hs.enabled = true; hs.select(.harp); hs.rate = 3; hs.bpm = 120; hs.octaves = 2; hs.gate = 1
    h.settings = hs
    for n: UInt8 in [48, 52, 55] { _ = h.noteIn(0x90, n, 100) }           // C major, latched
    // C: 48 55 60 64 67 72 | 67 64 60 55 → 10 strings over one bar (96 000 samples at 120 BPM)
    var played: [(note: Int, time: Int)] = []
    var damped: [(note: Int, time: Int)] = []
    var hT = 0, changed = false
    while hT < 48_000 * 3 {
        if !changed && hT >= 18_000 {                                  // between beats 1 and 2: F major
            changed = true
            for n: UInt8 in [48, 52, 55] { _ = h.noteIn(0x80, n, 0) }     // C let go (still latched)
            for n: UInt8 in [53, 57, 60] { _ = h.noteIn(0x90, n, 100) }
        }
        h.render(sampleTime: Double(hT), hostTime: mach_absolute_time(), frames: 512, sampleRate: 48_000) { st, d1, d2, off in
            if st & 0xF0 == 0x90 && d2 > 0 { played.append((Int(d1), hT + off)) }
            else if st & 0xF0 == 0x80 { damped.append((Int(d1), hT + off)) }
        }
        hT += 512
    }
    let fOnly: Set<Int> = [53, 57, 65, 69, 77]                         // strings of F, not of C
    let first = played.firstIndex { fOnly.contains($0.note) }
    check(played.prefix(3).map { $0.note } == [48, 55, 60], "before the beat, the old chord goes on")
    if let f = first {
        check(played[f].time == 28_800, "the new chord comes in after the next beat (beat 2), on the string due there in the even spread (sample \(played[f].time))")
        check(played[f].note > 60, "it carries on upward from where the hand was (\(played[f].note) after 60)")
        let cut = damped.filter { $0.time == played[f].time }.map { $0.note }
        check(cut.contains(55) && cut.contains(48) && !cut.contains(60),
              "on the change, G and the old bass (C2) are damped, C4 (common to both chords) rings on (cut: \(cut))")
        check(played.contains { $0.note == 53 && $0.time == 96_000 }, "the cycle stays on the bar: F's bass string on the downbeat of bar 2")
        let after = played.filter { $0.time >= played[f].time - 9_600 && $0.time <= 96_000 }.map { $0.time }
        let gaps = zip(after, after.dropFirst()).map { $1 - $0 }
        check(!gaps.isEmpty && gaps.allSatisfy { abs($0 - 9600) <= 340 }, "no hitch at the change: strings evenly spread across it, each touched at most 7 ms late (finger, hand) (\(gaps.min() ?? 0)…\(gaps.max() ?? 0))")
    } else {
        check(false, "the new chord is played")
    }
}

do {
    // a chord's keys never land together: the first cycle must not crawl on the first key alone
    let h = Arpeggiator()
    var hs = h.settings; hs.enabled = true; hs.select(.harp); hs.rate = 3; hs.bpm = 120; hs.octaves = 2; hs.gate = 1
    h.settings = hs
    var played: [Int] = []
    var firstNote = -1
    var hT = 0
    let keys: [(at: Int, note: UInt8)] = [(0, 52), (512, 48), (1024, 55)]     // E, then C, then G, ~10 ms apart
    while hT < 96_000 {
        for k in keys where k.at == hT { _ = h.noteIn(0x90, k.note, 100) }
        h.render(sampleTime: Double(hT), hostTime: mach_absolute_time(), frames: 512, sampleRate: 48_000) { st, d1, d2, off in
            if st & 0xF0 == 0x90 && d2 > 0 { played.append(hT + off); if firstNote < 0 { firstNote = Int(d1) } }
        }
        hT += 512
    }
    check(played.count >= 9, "keys landing a few ms apart join the first cycle: full speed from the start (\(played.count) strings in the first bar)")
    check(firstNote == 48, "the first string is the chord's bass (C), not the first key pressed (E): got \(firstNote)")
}

section("Capture (2-minute rings, MIDI, SMF)")
func captureTests() {
    let sr = 1000.0                                   // 1 kHz: 120 s = 120 000 frames
    let rec = CaptureRecorder(sampleRate: sr)
    let frames = 100
    let abl = AudioBufferList.allocate(maximumBuffers: 2)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    abl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: l)
    abl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: r)
    var total = 0
    func cycle(drums: Bool = true, played: Bool = false) {
        rec.cycleBegin()
        for i in 0..<frames { l[i] = Float(total + i); r[i] = -Float(total + i) }
        rec.writeInstrument(abl.unsafeMutablePointer, frames: frames, silent: false)
        for i in 0..<frames { l[i] = 2 * Float(total + i); r[i] = 2 * Float(total + i) }
        rec.writeFX(abl.unsafeMutablePointer, frames: frames, silent: false)
        if drums {
            for i in 0..<frames { l[i] = 1; r[i] = 1 }
            rec.writeDrums(abl.unsafeMutablePointer, frames: frames, silent: false)
        }
        rec.arpEvent(0x90, 60, 100, offset: 10)
        if played { rec.recordPlayed(0x90, 48, 90, length: 3) }
        rec.cycleEnd(frames: frames)
        total += frames
    }
    for k in 0..<50 { cycle(drums: k % 2 == 0, played: k == 20) }      // 5 s
    guard let a = rec.snapshot(Set(CaptureRecorder.Track.allCases)) else { check(false, "snapshot"); return }
    check(a.frames == 5000, "less than 2 min played: the file holds what exists (5 s)")
    check(a.instrument!.l[0] == 0 && a.instrument!.l[4999] == 4999 && a.instrument!.r[1234] == -1234,
          "Instrument: every sample in place")
    check(a.mix!.l[50] == 101 && a.mix!.l[150] == 300, "Mix = instrument + FX + DRUMS (DRUMS silent when not rendered)")
    check(a.instrumentFX!.l[150] == 300, "Instrument + FX: no DRUMS in it")
    check(a.drums!.l[50] == 1 && a.drums!.l[150] == 0, "DRUMS stem: the drums alone")
    if let lat = rec.snapshot([.instrumentFX, .mix], fxLatency: 30) {
        check(lat.instrumentFX!.l[0] == 60 && lat.instrumentFX!.l[4969] == 2 * 4999 && lat.instrumentFX!.l[4970] == 0,
              "effects latency (30 samples) compensated: Instrument + FX lines up with Instrument")
        check(lat.mix!.l[20] == 2 * 50 + 1, "…and in the mix, against the DRUMS")
    } else { check(false, "latency snapshot") }
    if let lat = rec.snapshot([.drums], fxLatency: 30) {
        check(lat.drums!.l[69] == 1 && lat.drums!.l[70] == 0, "DRUMS (played late by the chain's latency) shifted back like Instrument + FX")
    } else { check(false, "latency snapshot (drums)") }
    check(a.midiArp.count == 50 && a.midiArp[3].frame == 310, "MIDI ARP: notes at their exact sample")
    check(a.midiPlayed.count == 1 && a.midiPlayed[0].frame == 2100, "MIDI played: at the cycle where the instrument plays it")
    // past 2 minutes: the ring wraps, only the last 120 s are kept
    for _ in 0..<1260 { cycle() }                     // +126 s → 131 s in all
    guard let b = rec.snapshot([.instrument]) else { check(false, "snapshot 2"); return }
    check(b.frames == 120_000 && b.instrument!.l[0] == Float(total - 120_000) && b.instrument!.l[119_999] == Float(total - 1),
          "past 2 minutes: exactly the last 120 s, oldest first")
    check(b.mix == nil && b.midiArp.isEmpty, "only the tracks asked for are copied")
    rec.prepare(sampleRate: 2000)
    check(rec.snapshot([.instrument]) == nil, "sample-rate change: the timeline starts over")

    // SMF: 120 BPM, 1 kHz → 1 beat = 500 frames = 960 ticks
    let ev: [CaptureRecorder.MIDIEvent] = [
        .init(frame: 0, status: 0x80, d1: 40, d2: 0, length: 3),      // note-off of a note played before the window
        .init(frame: 500, status: 0x90, d1: 60, d2: 100, length: 3),
        .init(frame: 1000, status: 0x80, d1: 60, d2: 0, length: 3),
        .init(frame: 1500, status: 0x90, d1: 64, d2: 90, length: 3),  // still held at the end
    ]
    let d = [UInt8](CaptureRecorder.smf(ev, sampleRate: sr, bpm: 120, totalFrames: 2000, name: "t"))
    check(Array(d[0..<4]) == Array("MThd".utf8) && d[12] == 0x03 && d[13] == 0xC0, "SMF header: type 0, 960 PPQ")
    let hex = d.map { String(format: "%02X", $0) }.joined()
    check(hex.contains("FF510307A120"), "SMF tempo 120 BPM (500 000 µs)")
    check(!hex.contains("802800"), "note-off without its note-on dropped")
    check(hex.contains("8740903C64") && hex.contains("8740803C00"), "note on beat 2, off on beat 3 (960 ticks each)")
    check(hex.hasSuffix("8740804000" + "00FF2F00"), "note still held: released at the end of the window")
    var noisy = ev
    for ch: UInt8 in 0..<16 { noisy.append(.init(frame: 10, status: 0xB0 | ch, d1: 123, d2: 0, length: 3)) }
    noisy.append(.init(frame: 20, status: 0xB0, d1: 64, d2: 127, length: 3))     // sustain on the played channel: kept
    noisy.append(.init(frame: 20, status: 0xB5, d1: 1, d2: 64, length: 3))       // CC on a channel with no note: dropped
    let nh = [UInt8](CaptureRecorder.smf(noisy.sorted { $0.frame < $1.frame }, sampleRate: sr, bpm: 120, totalFrames: 2000, name: "t"))
        .map { String(format: "%02X", $0) }.joined()
    check(!nh.contains("7B00") && nh.contains("B0407F") && !nh.contains("B50140"),
          "SMF: one channel only (no All Notes Off on 16 channels → one track in Logic), pedal kept")
    // leading silence cut, to the sample, the same for every kept track
    let n = 1000
    var sn = CaptureRecorder.Snapshot(sampleRate: sr, frames: n)
    sn.instrument = ((0..<n).map { Float($0 < 300 ? 0 : 0.5) }, [Float](repeating: 0, count: n))
    sn.mix = ([Float](repeating: 0, count: n), (0..<n).map { Float($0 < 250 ? 0.000001 : 1) })   // −120 dB before: silence
    sn.midiPlayed = [.init(frame: 50, status: 0x80, d1: 40, d2: 0, length: 3),
                     .init(frame: 100, status: 0xB0, d1: 64, d2: 127, length: 3),
                     .init(frame: 280, status: 0x90, d1: 60, d2: 90, length: 3)]
    let all: [CaptureRecorder.Track] = [.instrument, .mix, .midiPlayed]
    let tr = CaptureRecorder.trimmed(sn, tracks: all)
    check(tr.frames == 750 && tr.mix!.r[0] == 1 && tr.instrument!.l[49] == 0 && tr.instrument!.l[50] == 0.5,
          "silence cut at the first sound of any track, to the sample (tracks stay aligned)")
    check(tr.midiPlayed.count == 2 && tr.midiPlayed[0] == .init(frame: 0, status: 0xB0, d1: 64, d2: 127, length: 3)
          && tr.midiPlayed[1].frame == 30, "MIDI shifted; pedal already down kept at 0; old note-off dropped")
    check(CaptureRecorder.trimmed(sn, tracks: [.instrument]).frames == 700, "only the kept tracks decide where it starts")
    var tail = CaptureRecorder.Snapshot(sampleRate: sr, frames: 1000)
    tail.instrument = ((0..<1000).map { Float($0 >= 100 && $0 < 600 ? 0.5 : 0) }, [Float](repeating: 0, count: 1000))
    tail.midiPlayed = [.init(frame: 100, status: 0x90, d1: 60, d2: 90, length: 3),
                       .init(frame: 650, status: 0x80, d1: 60, d2: 0, length: 3)]
    let tt = CaptureRecorder.trimmed(tail, tracks: [.instrument, .midiPlayed])
    check(tt.frames == 551 && tt.instrument!.l[499] == 0.5 && tt.midiPlayed[1].frame == 550,
          "trailing silence cut after the last sound or MIDI event (here the note-off)")
    let quiet = CaptureRecorder.Snapshot(sampleRate: sr, frames: 10)
    check(CaptureRecorder.trimmed(quiet, tracks: all).frames == 10, "nothing at all: nothing cut (nothing written)")
    // start on beat 1 of the bar (120 BPM at 1 kHz: 500 frames a beat, 2000 a bar)
    let g = [CaptureRecorder.GridPoint(frame: 0, beat: 1, bpm: 120)]               // frame 0 = beat 2 of a bar
    check(CaptureRecorder.downbeat(before: 2300, grid: g, sampleRate: sr) == 1500, "beat 1 of the bar holding the first sound")
    check(CaptureRecorder.downbeat(before: 1500, grid: g, sampleRate: sr) == 1500, "first sound right on beat 1: starts there")
    check(CaptureRecorder.downbeat(before: 100, grid: g, sampleRate: sr) == -500, "downbeat before the 2 minutes: before the window")
    check(CaptureRecorder.downbeat(before: 100, grid: [], sampleRate: sr) == nil, "no grid known: no bar")
    var sb = CaptureRecorder.Snapshot(sampleRate: sr, frames: 4000)
    sb.instrument = ((0..<4000).map { Float($0 < 2300 ? 0 : 0.5) }, [Float](repeating: 0, count: 4000))
    sb.midiArp = [.init(frame: 2300, status: 0x90, d1: 60, d2: 90, length: 3)]
    sb.grid = g
    let ob = CaptureRecorder.trimmed(sb, tracks: [.instrument, .midiArp], onBar: true)
    check(ob.frames == 4000 && ob.instrument!.l[799] == 0 && ob.instrument!.l[800] == 0.5 && ob.midiArp[0].frame == 800,
          "files start on the downbeat, the first sound 800 samples later (beat 2.6)")
    check(ob.instrument!.l[2499] == 0.5 && ob.instrument!.l[2500] == 0 && ob.instrument!.l.count == 4000,
          "…and end on the next downbeat: whole bars (2 here), silence after the last sound")
    var sp = sb
    sp.instrument = ((0..<4000).map { Float($0 < 100 ? 0 : 0.5) }, [Float](repeating: 0, count: 4000))
    sp.midiArp = []
    let pd = CaptureRecorder.trimmed(sp, tracks: [.instrument], onBar: true)
    check(pd.frames == 6000 && pd.instrument!.l[599] == 0 && pd.instrument!.l[600] == 0.5,
          "downbeat before the 2 minutes: silence added up to it")
    // last phrase: after a pause of more than 3 beats (1500 frames at 120 BPM, 1 kHz), start there
    var ph = CaptureRecorder.Snapshot(sampleRate: sr, frames: 6000)
    let playing: (Int) -> Bool = { ($0 < 1000) || ($0 >= 3000 && $0 < 4000) || $0 >= 4800 }   // pauses: 2000, then 800
    ph.dry = ((0..<6000).map { Float(playing($0) ? 0.5 : 0) }, [Float](repeating: 0, count: 6000))
    ph.instrument = ph.dry
    ph.drums = ([Float](repeating: 0.3, count: 6000), [Float](repeating: 0.3, count: 6000))   // DRUMS all along
    let lp = CaptureRecorder.trimmed(ph, tracks: [.instrument, .drums], bpm: 120)
    check(lp.frames == 3000 && lp.instrument!.l[0] == 0.5, "after a pause of more than 3 beats: starts on the next phrase (DRUMS ignored)")
    var ph2 = ph
    ph2.dry = ((0..<6000).map { Float($0 < 1000 || $0 >= 2200 ? 0.5 : 0) }, [Float](repeating: 0, count: 6000))
    ph2.instrument = ph2.dry
    check(CaptureRecorder.trimmed(ph2, tracks: [.instrument, .drums], bpm: 120).frames == 6000,
          "a pause of 1200 samples (2.4 beats): same phrase, nothing cut")
    // latency a plugin does not report: measured on the signal
    var rng: UInt32 = 12345
    let noise: [Float] = (0..<20_000).map { _ in rng = rng &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: rng)) / Float(Int32.max) }
    let delayed = [Float](repeating: 0, count: 37) + noise.prefix(20_000 - 37).map { $0 * 0.7 }
    check(CaptureRecorder.residualLag(dry: (noise, noise), fx: (delayed, delayed), maxLag: 200) == 37,
          "unreported effect latency found by correlation (37 samples)")
    let other: [Float] = (0..<20_000).map { _ in rng = rng &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: rng)) / Float(Int32.max) }
    check(CaptureRecorder.residualLag(dry: (noise, noise), fx: (other, other), maxLag: 200) == 0,
          "nothing in common: no shift")
    // tempo inside the WAV ("acid" chunk)
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent("aurack-test.wav")
    try? FileManager.default.removeItem(at: wav)
    do {
        try CaptureRecorder.writeWAV(([Float](repeating: 0.1, count: 48_000), [Float](repeating: 0.1, count: 48_000)), sampleRate: 48_000, to: wav)
        try CaptureRecorder.addTempo(to: wav, bpm: 126, frames: 48_000, sampleRate: 48_000)
        let b = [UInt8](try Data(contentsOf: wav))
        let riff = Int(b[4]) | Int(b[5]) << 8 | Int(b[6]) << 16 | Int(b[7]) << 24
        let tail = Array(b.suffix(32))
        let tempo = Float(bitPattern: UInt32(tail[28]) | UInt32(tail[29]) << 8 | UInt32(tail[30]) << 16 | UInt32(tail[31]) << 24)
        check(Array(tail[0..<4]) == Array("acid".utf8) && tempo == 126 && tail[20] == 2 && riff == b.count - 8,
              "WAV carries its tempo (126 BPM, 2 beats, RIFF size updated)")
        let f = try AVAudioFile(forReading: wav)
        check(f.length == 48_000, "the WAV still reads as audio after it")
    } catch { check(false, "WAV tempo: \(error)") }
    // an instrument with its own noise floor (amp hiss −63 dBFS): silence is just above it
    var hiss = CaptureRecorder.Snapshot(sampleRate: 48_000, frames: 480_000)
    var seed: UInt32 = 7
    let hl: [Float] = (0..<480_000).map { i in
        seed = seed &* 1664525 &+ 1013904223
        let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.0007
        return i >= 200_000 && i < 300_000 ? noise + 0.3 * sinf(Float(i) * 0.05) : noise
    }
    hiss.instrumentFX = (hl, hl)
    let ht = CaptureRecorder.trimmed(hiss, tracks: [.instrumentFX], bpm: 120)
    check(ht.frames > 99_000 && ht.frames < 101_000, "noise floor of the instrument (−63 dBFS hiss) is silence: starts at the first note (got \(ht.frames))")
    let onlyCC: [CaptureRecorder.MIDIEvent] = [.init(frame: 0, status: 0xB0, d1: 64, d2: 0, length: 3),
                                               .init(frame: 0, status: 0xE0, d1: 0, d2: 64, length: 3)]
    let ccHex = [UInt8](CaptureRecorder.smf(onlyCC, sampleRate: sr, bpm: 120, totalFrames: 100, name: "t"))
        .map { String(format: "%02X", $0) }.joined()
    check(!ccHex.contains("B04000") && !ccHex.contains("E00040"), "no note played: the controller housekeeping is not written")
    // audit fixes
    var loud = CaptureRecorder.Snapshot(sampleRate: 48_000, frames: 480_000)
    let pad: [Float] = (0..<480_000).map { i in i < 100_000 ? 0.003 * sinf(Float(i) * 0.01) : 0.2 * sinf(Float(i) * 0.01) }
    loud.instrumentFX = (pad, pad)
    check(CaptureRecorder.noiseGate((pad, pad)) == CaptureRecorder.silence,
          "playing without a pause: no noise floor taken from the music (soft intro kept)")
    var tailMIDI = CaptureRecorder.Snapshot(sampleRate: sr, frames: 5000)
    tailMIDI.midiArp = [.init(frame: 100, status: 0x90, d1: 60, d2: 90, length: 3),
                        .init(frame: 600, status: 0x80, d1: 60, d2: 0, length: 3),
                        .init(frame: 4500, status: 0xB0, d1: 64, d2: 0, length: 3)]   // pedal resent on a reload
    check(CaptureRecorder.trimmed(tailMIDI, tracks: [.midiArp]).frames == 501,
          "controllers resent by AU Rack after playing do not stretch the file")
    var arpTrim = CaptureRecorder.Snapshot(sampleRate: sr, frames: 6000)
    arpTrim.dry = ((0..<6000).map { Float($0 < 1000 || $0 >= 4000 ? 0.5 : 0) }, [Float](repeating: 0, count: 6000))
    arpTrim.instrument = arpTrim.dry
    arpTrim.arpNotes = [200]                                                        // arpeggio only in the first phrase
    check(!CaptureRecorder.trimmed(arpTrim, tracks: [.instrument], bpm: 120).arpPlayed,
          "an arpeggio outside the kept phrase does not bring MIDI ARP back")
    let rw = CaptureRecorder(sampleRate: 1000)
    let one = AudioBufferList.allocate(maximumBuffers: 2)
    let bl = UnsafeMutablePointer<Float>.allocate(capacity: 100), br = UnsafeMutablePointer<Float>.allocate(capacity: 100)
    one[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 400, mData: bl)
    one[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 400, mData: br)
    var pos = 0
    for _ in 0..<1500 {                                                            // 150 s
        rw.cycleBegin()
        for i in 0..<100 { bl[i] = Float(pos + i); br[i] = 0 }
        rw.writeInstrument(one.unsafeMutablePointer, frames: 100, silent: false)
        rw.cycleEnd(frames: 100); pos += 100
    }
    let keyAt = 135_000                                                             // ⌘K 15 s ago
    if let w = rw.snapshot([.instrument], from: keyAt - 120_000) {
        check(w.instrument!.l[0] == Float(keyAt - 120_000) && w.frames == 135_000,
              "capture after a 15 s tail wait: the 2 minutes before ⌘K, intact, plus the tail")
    } else { check(false, "tail-wait snapshot") }
    if let w = rw.snapshot([.instrument], from: 0) {
        check(w.instrument!.l[0] == Float(150_000 - 140_000 + 2_000), "never reads what the rings already wrote over")
    } else { check(false, "clamped snapshot") }
    // the tempo map goes into the MIDI file (tempo changed while playing)
    let tg = [CaptureRecorder.GridPoint(frame: -100, beat: 0, bpm: 120), CaptureRecorder.GridPoint(frame: 1000, beat: 2, bpm: 60)]
    let tm = CaptureRecorder.tempoMap(tg, frames: 3000, fallback: 99)
    check(tm.count == 2 && tm[0].bpm == 120 && tm[1].frame == 1000 && tm[1].bpm == 60, "tempo map: 120 at the start, 60 from frame 1000")
    let tev: [CaptureRecorder.MIDIEvent] = [.init(frame: 0, status: 0x90, d1: 60, d2: 90, length: 3),
                                            .init(frame: 2000, status: 0x80, d1: 60, d2: 0, length: 3)]
    let th = [UInt8](CaptureRecorder.smf(tev, sampleRate: sr, bpm: 99, totalFrames: 3000, name: "t", tempo: tm))
        .map { String(format: "%02X", $0) }.joined()
    // 120 BPM for 1000 frames = 1920 ticks, then 60 BPM: frame 2000 = 1920 + 960 = 2880 ticks → off 960 after the change
    check(th.contains("FF510307A120") && th.contains("8F00FF51030F4240") && th.contains("8740803C00"),
          "MIDI file carries the tempo change; the note-off lands where it was played")
}
captureTests()

section("Autostart (first note = beat 1)")
do {
    let ar = Arpeggiator()
    var st = ar.settings; st.enabled = true; st.mode = .up; st.rate = 3; st.bpm = 120; st.latch = false
    ar.settings = st
    ar.setDrumsAudible(true)
    ar.setGridLocked(true)                                     // DRUMS switched on, nothing played
    check(ar.gridForDrums(start: 1000, frames: 512, hostTime: 0, sampleRate: 48_000)?.waiting == true, "DRUMS on, nothing played: waiting")
    let t0 = mach_absolute_time()
    check(ar.played(0x90, 60, 100, hostTime: t0), "first note restarts the grid")
    _ = ar.noteIn(0x90, 60, 100)
    let g = ar.gridForDrums(start: 5120, frames: 512, hostTime: 0, sampleRate: 48_000)
    check(g?.origin == 5632 && g?.waiting == false, "beat 1 = the next cycle's start, whoever takes the restart first")
    var first: Int?, early = false
    ar.render(sampleTime: 5120, hostTime: t0, frames: 512, sampleRate: 48_000) { st, _, d2, off in
        if st & 0xF0 == 0x90 && d2 > 0 { early = true }
    }
    ar.render(sampleTime: 5632, hostTime: t0, frames: 512, sampleRate: 48_000) { st, _, d2, off in
        if st & 0xF0 == 0x90 && d2 > 0 && first == nil { first = off }
    }
    check(!early && first == 0, "arpeggio's first step on that same beat 1 as the first kick")
    // DRUMS rendered this cycle before the restart: next cycle, their first step is step 0, on beat 1
    check(DrumMachine.firstUnplayedStep(sampleTime: 5632, origin: 5632, step: 6000) == 0, "the first kick is not skipped")
    check(ar.played(0x90, 64, 100, hostTime: t0 + 1) == false, "next notes: the grid keeps running")
    // DRUMS switched on while the instrument already sounds (its own arpeggiator in latch): no wait
    let live = Arpeggiator()
    var lv = live.settings; lv.bpm = 120; live.settings = lv
    live.setDrumsAudible(true)
    live.setGridLocked(true, sounding: true)
    check(live.gridForDrums(start: 1000, frames: 512, hostTime: 0, sampleRate: 48_000)?.waiting == false,
          "DRUMS on while the instrument plays: they start at once")
    // a session opened with the DRUMS on (they were already on): they wait for the first note
    let reopened = Arpeggiator()
    reopened.setDrumsAudible(true); reopened.setGridLocked(true); reopened.disarmGroove()
    _ = reopened.gridForDrums(start: 0, frames: 512, hostTime: 0, sampleRate: 48_000)
    reopened.armIfQuiet()
    check(reopened.gridForDrums(start: 512, frames: 512, hostTime: 0, sampleRate: 48_000)?.waiting == true,
          "session opened with DRUMS on: they wait for the first note (AUTOSTART)")
    // Space, second press (AUTOSTART): the groove waits for the next chord, which is beat 1
    let byHand = Arpeggiator()
    var bh = byHand.settings; bh.enabled = true; bh.latch = true; bh.mode = .up; bh.bpm = 120
    byHand.settings = bh
    _ = byHand.noteIn(0x90, 60, 100); _ = byHand.noteIn(0x80, 60, 0)      // a latched chord
    byHand.setDrumsAudible(true); byHand.setGridLocked(true); byHand.disarmGroove()
    _ = byHand.gridForDrums(start: 1000, frames: 512, hostTime: 0, sampleRate: 48_000)
    check(byHand.resumeGroove(), "Space, keys released: the groove waits")
    check(byHand.gridForDrums(start: 1512, frames: 512, hostTime: 0, sampleRate: 48_000)?.waiting == true,
          "Space: DRUMS silent until the next chord")
    var spaceNotes = 0
    byHand.render(sampleTime: 2024, hostTime: mach_absolute_time(), frames: 48_000, sampleRate: 48_000) { st, _, d2, _ in
        if st & 0xF0 == 0x90 && d2 > 0 { spaceNotes += 1 }
    }
    check(spaceNotes == 0, "Space: the latched chord is let go (no arpeggio until the next chord)")
    check(byHand.played(0x90, 62, 100, hostTime: mach_absolute_time()), "Space then the next chord: beat 1")
    // keys still held when Space is pressed: they play at once, on the running grid
    let keyDown = Arpeggiator()
    keyDown.setDrumsAudible(true); keyDown.setGridLocked(true); keyDown.disarmGroove()
    keyDown.played(0x90, 60, 100, hostTime: mach_absolute_time())
    check(!keyDown.resumeGroove(), "Space with a key held: back at once")
    // AUTOSTART off: back at once, latched chord included
    let noAuto = Arpeggiator()
    noAuto.autostart = false
    check(!noAuto.resumeGroove(), "Space, AUTOSTART off: back at once")
    noAuto.autostart = true
    // nothing playing for 2 bars (no DRUMS, no arpeggio, no key down): the next note is beat 1 again
    let solo = Arpeggiator()
    var so = solo.settings; so.bpm = 120; solo.settings = so
    solo.played(0x90, 60, 100, hostTime: t0)
    _ = solo.gridForDrums(start: 100, frames: 512, hostTime: 0, sampleRate: 48_000)
    solo.played(0x80, 60, 0, hostTime: t0)
    let oneSec = UInt64(1 / Arpeggiator.timebase)
    check(solo.played(0x90, 62, 100, hostTime: t0 + oneSec) == false, "a pause shorter than 2 bars: same grid")
    solo.played(0x80, 62, 0, hostTime: t0 + oneSec)
    check(solo.played(0x90, 64, 100, hostTime: t0 + 6 * oneSec), "silent for more than 2 bars: new beat 1")
    // sustain pedal held: the notes still ring, it is not silence
    solo.played(0x80, 64, 0, hostTime: t0 + 6 * oneSec)
    solo.played(0xB0, 64, 127, hostTime: t0 + 7 * oneSec)
    check(solo.played(0x90, 65, 100, hostTime: t0 + 20 * oneSec) == false, "pedal down: still the same phrase, same grid")
    solo.played(0x80, 65, 0, hostTime: t0 + 21 * oneSec)
    solo.played(0xB0, 64, 0, hostTime: t0 + 22 * oneSec)
    check(solo.played(0x90, 67, 100, hostTime: t0 + 24 * oneSec) == false, "2 bars counted from the pedal let go, not from the last note")
}

section("CHORD: a chord's keys never land together")
do {
    let ar = Arpeggiator()
    var st = ar.settings; st.enabled = true; st.mode = .chord; st.rate = 3; st.bpm = 120; st.latch = false; st.pattern = 0
    ar.settings = st
    _ = ar.noteIn(0x90, 60, 100)                                  // first key: the step fires with it alone
    var ons: [Int] = []
    ar.render(sampleTime: 0, hostTime: mach_absolute_time(), frames: 512, sampleRate: 48_000) { st, d1, d2, _ in
        if st & 0xF0 == 0x90 && d2 > 0 { ons.append(Int(d1)) }
    }
    _ = ar.noteIn(0x90, 64, 100); _ = ar.noteIn(0x90, 67, 100)   // 10 ms later
    ar.render(sampleTime: 512, hostTime: mach_absolute_time(), frames: 512, sampleRate: 48_000) { st, d1, d2, off in
        if st & 0xF0 == 0x90 && d2 > 0 { ons.append(Int(d1)) }
    }
    check(ons.sorted() == [60, 64, 67], "keys arriving just after the step join it (whole first chord)")
}

section("DRUMS: every step at any tempo")
do {
    // 132 BPM at 48 kHz: a 16th every 5454.545… samples, steps between samples; 128-frame buffers
    for (bpm, frames) in [(132.0, 128), (126.0, 256), (120.0, 512), (137.3, 64)] {
        let step = 48_000 * 60 / bpm / 4
        let origin = 1234.567
        var played = 0, t = 0.0
        while t < 48_000 * 60 {                                      // one minute
            let k0 = DrumMachine.firstUnplayedStep(sampleTime: t, origin: origin, step: step)
            var boundary = origin + k0 * step
            for i in 0..<frames where t + Double(i) >= boundary { played += 1; boundary += step }
            t += Double(frames)
        }
        let expected = Int(((t - 1 - origin) / step).rounded(.down)) + 1
        check(played == expected, "\(bpm) BPM, \(frames)-sample buffers: no step lost in a minute (\(played)/\(expected))")
    }
}

runStressTests()

print(failures == 0 ? "✓ All \(passed) tests passed." : "\n\(failures) test(s) FAILED, \(passed) passed.")
exit(failures == 0 ? 0 : 1)
