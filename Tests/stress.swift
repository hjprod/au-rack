import Foundation
import AVFoundation

// STRESS TESTS — random playing, random settings, random buffer sizes, engine restarts, threads
// hammering the shared state, ring overflows, every file written then read back. Deterministic:
// each run uses the same seeds, so a failure always comes back the same way.

/// Small deterministic random generator (xorshift64*).
struct Rand {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s >> 12; s ^= s << 25; s ^= s >> 27; return s &* 2685821657736338717 }
    mutating func int(_ r: Range<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
    mutating func double(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * Double(next() >> 11) / Double(1 << 53) }
    mutating func pick<T>(_ a: [T]) -> T { a[int(0..<a.count)] }
    mutating func chance(_ p: Double) -> Bool { double(0, 1) < p }
}

/// Stereo float buffers for the DRUMS render.
final class TestBuffers {
    let abl: UnsafeMutableAudioBufferListPointer
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
    let capacity: Int
    init(_ capacity: Int) {
        self.capacity = capacity
        l = .allocate(capacity: capacity); r = .allocate(capacity: capacity)
        abl = AudioBufferList.allocate(maximumBuffers: 2)
    }
    func prepare(_ frames: Int) {
        abl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: l)
        abl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: r)
    }
    deinit { l.deallocate(); r.deallocate(); free(abl.unsafeMutablePointer) }
}

func runStressTests() {
    stressArpFuzz()
    stressArpRestartAndBigBuffers()
    stressDrums()
    stressThreads()
    stressCaptureRings()
    stressSMF()
    stressTrimAndFiles()
    stressSignalEdges()
    translationTests()
    loudnessTests()
}

// MARK: - MAKE-UP advice (loudness)

func loudnessTests() {
    section("MAKE-UP advice: loudness (BS.1770 / EBU R128), target −18 LUFS")
    func sine(_ sr: Double, seconds: Double, dBFS: Double, hz: Double = 1000) -> [Float] {
        let a = pow(10, dBFS / 20)
        return (0..<Int(sr * seconds)).map { Float(a * sin(2 * .pi * hz * Double($0) / sr)) }
    }
    for sr in [44_100.0, 48_000.0, 96_000.0] {
        let m = LoudnessMeter(sampleRate: sr)
        let x = sine(sr, seconds: 10, dBFS: -18)
        m.feed(l: x, r: x, gainDB: 0)
        check(abs((m.loudness ?? 0) + 18) < 0.15 && abs(m.advice ?? 9) < 0.15,
              "1 kHz at −18 dBFS on both sides, \(Int(sr)) Hz: −18 LUFS (got \(String(format: "%.2f", m.loudness ?? 0))), advice 0 dB")
    }
    do {
        let m = LoudnessMeter(sampleRate: 48_000)
        let x = sine(48_000, seconds: 10, dBFS: -12)
        m.feed(l: x, r: x, gainDB: 6)                                 // 6 dB of it is the make-up
        check(abs((m.loudness ?? 0) + 18) < 0.15 && abs(m.advice ?? 9) < 0.15,
              "the make-up already applied is taken out: −12 LUFS heard with +6 dB make-up → −18 before it, advice 0 dB")
    }
    do {
        let m = LoudnessMeter(sampleRate: 48_000)
        let x = sine(48_000, seconds: 10, dBFS: -30), z = [Float](repeating: 0, count: 48_000 * 20)
        m.feed(l: x, r: x, gainDB: 0); m.feed(l: z, r: z, gainDB: 0)
        check(abs((m.advice ?? 0) - 12) < 0.2, "quiet session (−30 LUFS) with 20 s of silence after: advice +12 dB, the pause not counted")
    }
    do {
        let m = LoudnessMeter(sampleRate: 48_000)
        let x = sine(48_000, seconds: 3, dBFS: -18)
        m.feed(l: x, r: x, gainDB: 0)
        let z = [Float](repeating: 0, count: 48_000 * 30)
        let silent = LoudnessMeter(sampleRate: 48_000)
        silent.feed(l: z, r: z, gainDB: 0)
        check(m.advice == nil && silent.advice == nil, "3 s of playing, or silence only: no advice yet")
    }
    do {
        let m = LoudnessMeter(sampleRate: 48_000)
        let x = sine(48_000, seconds: 10, dBFS: -60)
        m.feed(l: x, r: x, gainDB: 0)
        check(m.advice == 24 && abs((m.needed ?? 0) - 42) < 0.3, "very quiet (−60 LUFS): advice capped at the knob's +24 dB, the real need (+42 dB) kept")
    }
    do {
        let m = LoudnessMeter(sampleRate: 48_000)
        let x = sine(48_000, seconds: 10, dBFS: 0)
        m.feed(l: x, r: x, gainDB: 0)
        check(m.advice == -12 && abs((m.needed ?? 0) + 18) < 0.3, "very loud (0 LUFS): advice capped at the knob's −12 dB, the real need (−18 dB) kept")
    }
}

// MARK: - Translations

/// Every text AU Rack shows has its French translation, with the same placeholders in the same
/// order (a %@ where the English has %ld would crash). Read from the sources themselves.
func translationTests() {
    section("Translations: every text in French")
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: "Sources"),
          let frText = try? String(contentsOfFile: "Resources/fr.lproj/Localizable.strings", encoding: .utf8) else {
        check(false, "sources and French strings readable (run from the project folder)")
        return
    }
    func matches(_ pattern: String, _ text: String) -> [[String]] {
        let re = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }
    var used = Set<String>()
    for n in names where n.hasSuffix(".swift") {
        guard let code = try? String(contentsOfFile: "Sources/" + n, encoding: .utf8) else { continue }
        for m in matches(#"\bLF?\("((?:[^"\\]|\\.)*)""#, code) { used.insert(m[0]) }
    }
    var fr: [String: String] = [:], duplicates: [String] = []
    for m in matches(#"^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";"#, frText) {
        if fr[m[0]] != nil { duplicates.append(m[0]) }
        fr[m[0]] = m[1]
    }
    let missing = used.filter { fr[$0] == nil }.sorted()
    func specifiers(_ s: String) -> [String] { matches(#"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(l{0,2}[duxXf]|@|%)"#, s).map { $0[0] } }
    let wrongPlaceholders = used.compactMap { k -> String? in
        guard let t = fr[k] else { return nil }
        return specifiers(k) == specifiers(t) ? nil : k
    }.sorted()
    check(used.count > 150, "\(used.count) texts found in the sources")
    check(missing.isEmpty, "every text has its French translation\(missing.isEmpty ? "" : " — missing: " + missing.joined(separator: " | "))")
    check(wrongPlaceholders.isEmpty, "same placeholders (%@, %ld…) in the same order in French\(wrongPlaceholders.isEmpty ? "" : " — wrong: " + wrongPlaceholders.joined(separator: " | "))")
    check(duplicates.isEmpty, "no text translated twice\(duplicates.isEmpty ? "" : " — " + duplicates.joined(separator: " | "))")
}

// MARK: - ARP

/// Thousands of random actions — notes, chords, every setting, mute, latch, on / off, DRUMS on /
/// off, AUTOSTART, tempo 30…300, buffers 16…4096, three sample rates, engine restarts (timeline
/// back to 0) — then checks every MIDI message the arpeggiator sent.
func stressArpFuzz() {
    section("Stress · ARP: random playing, settings and buffers")
    var maxHeld = 0.0, badOffset = 0, badBytes = 0, stuck = 0, notesPlayed = 0, restarts = 0
    for seed: UInt64 in 1...8 {
        var r = Rand(seed)
        let ar = Arpeggiator()
        var st = ar.settings; st.enabled = true; st.bpm = 128; ar.settings = st
        let sr = [44_100.0, 48_000.0, 96_000.0][Int(seed % 3)]
        var t = Double(r.int(0..<1_000_000))           // render timeline (restarts send it back to 0)
        var wall = 0.0                                  // real time, in seconds (never goes back)
        var onSince = [Double?](repeating: nil, count: 128)
        var host = mach_absolute_time()
        for _ in 0..<5000 {
            switch r.int(0..<24) {
            case 0..<9:                                                     // keys
                let n = UInt8(r.int(24..<108))
                if r.chance(0.55) {
                    let v = UInt8(r.int(1..<128))
                    ar.played(0x90, n, v, hostTime: host); _ = ar.noteIn(0x90, n, v)
                } else {
                    ar.played(0x80, n, 0, hostTime: host); _ = ar.noteIn(0x80, n, 0)
                }
            case 9:  st = ar.settings; st.select(r.pick(Arpeggiator.Mode.allCases)); ar.settings = st
            case 10: st = ar.settings; st.rate = r.pick(Arpeggiator.allowedRates(for: st.mode)); ar.settings = st
            case 11: st = ar.settings; st.octaves = r.int(1..<5); st.pattern = r.int(0..<Arpeggiator.patterns.count); ar.settings = st
            case 12: st = ar.settings; st.gate = r.double(0.05, 1); st.swing = r.pick(Arpeggiator.swingPresets); ar.settings = st
            case 13: st = ar.settings; st.latch.toggle(); ar.settings = st
            case 14: st = ar.settings; st.muted = st.muted == true ? nil : true; ar.settings = st
            case 15: st = ar.settings; st.bpm = r.double(30, 300); ar.settings = st
            case 16: if r.chance(0.3) { st = ar.settings; st.enabled.toggle(); ar.settings = st }
            case 17: let on = r.chance(0.5); ar.setDrumsAudible(on); ar.setGridLocked(on, sounding: r.chance(0.3))
            case 18: ar.played(0xB0, 64, r.chance(0.5) ? 127 : 0, hostTime: host)      // sustain pedal
            case 20: ar.disarmGroove()
            case 21: if r.chance(0.1) { ar.reset() }
            default: break
            }
            let frames = r.pick([16, 64, 128, 256, 512, 1024, 4096])
            if r.chance(0.002) { t = 0; restarts += 1 }                    // engine restarted
            _ = ar.gridForDrums(start: t, frames: frames, hostTime: host, sampleRate: sr)
            ar.render(sampleTime: t, hostTime: host, frames: frames, sampleRate: sr) { status, d1, d2, off in
                if off < 0 || off > frames { badOffset += 1 }
                if d1 > 127 || d2 > 127 { badBytes += 1 }
                let at = wall + Double(max(0, off)) / sr
                if status & 0xF0 == 0x90 && d2 > 0 {
                    notesPlayed += 1
                    if onSince[Int(d1)] == nil { onSince[Int(d1)] = at }
                } else if status & 0xF0 == 0x80, let since = onSince[Int(d1)] {
                    maxHeld = max(maxHeld, at - since)
                    onSince[Int(d1)] = nil
                }
            }
            t += Double(frames); wall += Double(frames) / sr
            host += UInt64(Double(frames) / sr / Arpeggiator.timebase)
        }
        // switched off: every note it played must be released
        st = ar.settings; st.enabled = false; ar.settings = st
        ar.render(sampleTime: t, hostTime: host, frames: 512, sampleRate: sr) { status, d1, _, _ in
            if status & 0xF0 == 0x80 { onSince[Int(d1)] = nil }
        }
        stuck += onSince.compactMap { $0 }.count
    }
    check(notesPlayed > 1_000, "8 random sessions, 40 000 actions: the arpeggiator played (\(notesPlayed) notes, \(restarts) engine restarts)")
    check(badOffset == 0, "every message inside its buffer (\(badOffset) outside)")
    check(badBytes == 0, "every MIDI byte valid (\(badBytes) invalid)")
    // the longest note there can be: a HARP bass string rings 2 × 8 steps of 1/4 at 30 BPM = 32 s
    check(maxHeld <= 32.2, String(format: "no note held longer than the longest possible one (%.2f s ≤ 32 s), engine restarts included", maxHeld))
    check(stuck == 0, "ARP switched off: no note left hanging (\(stuck))")
}

/// Engine restart (sample time back to 0) with the DRUMS on: the bar grid goes on where it was.
/// Big buffers at fast rates: never a step before beat 1.
func stressArpRestartAndBigBuffers() {
    section("Stress · ARP: engine restart, big buffers")
    do {
        let ar = Arpeggiator()
        var st = ar.settings; st.enabled = true; st.mode = .up; st.rate = 3; st.bpm = 120; st.gate = 0.5; ar.settings = st
        ar.setDrumsAudible(true); ar.setGridLocked(true); ar.disarmGroove()
        _ = ar.noteIn(0x90, 60, 100); _ = ar.noteIn(0x90, 64, 100)
        var t = 3_000_000.0, wall = 0.0
        var onTimes: [Double] = []
        var lastBeat = -1.0, beatJump = 0.0
        for cycle in 0..<400 {
            if cycle == 200 { t = 0 }                               // engine restarted (an effect added)
            if let g = ar.gridForDrums(start: t, frames: 512, hostTime: 0, sampleRate: 48_000) {
                let beat = (t - g.origin) / 24_000
                if lastBeat >= 0 { beatJump = max(beatJump, abs(beat - lastBeat - 512.0 / 24_000)) }
                lastBeat = beat
            }
            ar.render(sampleTime: t, hostTime: 0, frames: 512, sampleRate: 48_000) { status, _, d2, off in
                if status & 0xF0 == 0x90 && d2 > 0 { onTimes.append(wall + Double(off)) }
            }
            t += 512; wall += 512
        }
        let gaps = zip(onTimes, onTimes.dropFirst()).map { $1 - $0 }
        check(gaps.allSatisfy { abs($0 - 6000) < 1 }, "restart: the arpeggio keeps its 1/16 steps, no gap, no double (\(gaps.min() ?? 0)…\(gaps.max() ?? 0) samples)")
        check(beatJump < 1e-6, "restart: the beat position sent to the plugins goes on without a jump")
    }
    do {
        // 300 BPM, 1/32 (1 200 samples a step), 4 096-sample buffers, AUTOSTART restart
        let ar = Arpeggiator()
        var st = ar.settings; st.enabled = true; st.mode = .up; st.rate = 5; st.bpm = 300; ar.settings = st
        ar.setDrumsAudible(true); ar.setGridLocked(true)
        let host = mach_absolute_time()
        _ = ar.gridForDrums(start: 0, frames: 4096, hostTime: host, sampleRate: 48_000)
        ar.played(0x90, 60, 100, hostTime: host); _ = ar.noteIn(0x90, 60, 100)
        let g = ar.gridForDrums(start: 4096, frames: 4096, hostTime: host, sampleRate: 48_000)
        var early = 0, first: Double?
        for c in 1..<6 {
            let start = Double(c * 4096)
            ar.render(sampleTime: start, hostTime: host, frames: 4096, sampleRate: 48_000) { status, _, d2, off in
                guard status & 0xF0 == 0x90 && d2 > 0 else { return }
                let at = start + Double(off)
                if let o = g?.origin, at < o { early += 1 }
                if first == nil { first = at }
            }
        }
        check(early == 0 && first == g?.origin, "1/32 at 300 BPM, 4 096-sample buffers: no step before beat 1, the first one on it")
    }
}

// MARK: - DRUMS (the real render)

func stressDrums() {
    section("Stress · DRUMS: real render, random tempo and buffers")
    var r = Rand(77)
    let bufs = TestBuffers(4096)
    var silenceFlag = ObjCBool(false)
    for run in 0..<6 {
        let ar = Arpeggiator()
        var st = ar.settings; st.bpm = r.double(60, 180); ar.settings = st
        ar.setDrumsAudible(true); ar.setGridLocked(true); ar.disarmGroove()
        let dm = DrumMachine(arp: ar)
        var ds = dm.settings; ds.enabled = true; ds.pattern = 3; dm.settings = ds
        var t = Double(r.int(0..<5_000_000))
        var beats = 0.0                         // musical time elapsed, summed cycle by cycle
        var tempoChanges = 0, nonFinite = 0, peak: Float = 0
        for _ in 0..<3000 {
            if r.chance(0.01) { st = ar.settings; st.bpm = r.double(30, 300); ar.settings = st; tempoChanges += 1 }
            let frames = r.pick([17, 64, 128, 256, 333, 512, 1024, 4096])
            bufs.prepare(frames)
            let bpm = ar.settings.bpm
            _ = dm.render(isSilence: &silenceFlag, sampleTime: t, hostTime: 0, frames: frames, abl: bufs.abl.unsafeMutablePointer)
            for i in 0..<frames {
                let v = bufs.l[i]
                if !v.isFinite { nonFinite += 1 } else { peak = max(peak, abs(v)) }
            }
            beats += Double(frames) * bpm / 60 / 48_000
            t += Double(frames)
        }
        // steps that should have played: every 16th from beat 0 (the first cycle) up to the last sample
        let expected = Int((beats * 4 - 1e-6).rounded(.down)) + 1
        let got = dm.stepsFired
        check(abs(got - expected) <= 1 && nonFinite == 0 && peak <= 1.5,
              "run \(run + 1): \(got) steps for \(expected) expected across \(tempoChanges) tempo changes; audio finite, peak \(String(format: "%.2f", peak))")
    }
    do {
        // engine restart while the DRUMS play: they go on, within one step
        let ar = Arpeggiator()
        var st = ar.settings; st.bpm = 128; ar.settings = st
        ar.setDrumsAudible(true); ar.setGridLocked(true); ar.disarmGroove()
        let dm = DrumMachine(arp: ar)
        var ds = dm.settings; ds.enabled = true; dm.settings = ds
        var t = 2_000_000.0
        let frames = 256
        bufs.prepare(frames)
        for c in 0..<2000 {
            if c == 1000 { t = 0 }
            _ = dm.render(isSilence: &silenceFlag, sampleTime: t, hostTime: 0, frames: frames, abl: bufs.abl.unsafeMutablePointer)
            t += Double(frames)
        }
        let expected = Double(2000 * frames) / (48_000 * 60 / 128 / 4)
        check(abs(Double(dm.stepsFired) - expected) <= 1.5, "engine restart: the DRUMS keep counting (\(dm.stepsFired) steps for ≈ \(Int(expected)))")
    }
    do {
        // instrument latency longer than a 16th: the first kick still on (delayed) beat 1, none before
        let ar = Arpeggiator()
        var st = ar.settings; st.bpm = 174; ar.settings = st
        ar.setDrumsAudible(true); ar.setGridLocked(true)
        let dm = DrumMachine(arp: ar)
        var ds = dm.settings; ds.enabled = true; dm.settings = ds
        dm.latencyFrames = 9_000                     // 187 ms: more than a 16th at 174 BPM (4 138 samples)
        bufs.prepare(512)
        let host = mach_absolute_time()
        _ = dm.render(isSilence: &silenceFlag, sampleTime: 0, hostTime: host, frames: 512, abl: bufs.abl.unsafeMutablePointer)
        ar.played(0x90, 60, 100, hostTime: host)
        var firstSoundAt: Int?
        for c in 1..<60 {
            _ = dm.render(isSilence: &silenceFlag, sampleTime: Double(c * 512), hostTime: host, frames: 512, abl: bufs.abl.unsafeMutablePointer)
            if firstSoundAt == nil, let i = (0..<512).first(where: { bufs.l[$0] != 0 }) { firstSoundAt = c * 512 + i }
        }
        check(firstSoundAt == 1024 + 9_000, "latency longer than a 16th: first kick exactly on beat 1 + latency, nothing before (at \(firstSoundAt ?? -1))")
    }
}

// MARK: - Threads

/// The MIDI thread, the main thread and the audio thread all at once, for real.
func stressThreads() {
    section("Stress · threads: MIDI, main and audio threads at once")
    let ar = Arpeggiator()
    var st = ar.settings; st.enabled = true; st.mode = .up; ar.settings = st
    let group = DispatchGroup()
    var sounding = [Bool](repeating: false, count: 128)
    var renders = 0
    group.enter()
    Thread.detachNewThread {                                           // MIDI thread: keys, pedal
        var r = Rand(5)
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            let n = UInt8(r.int(36..<96))
            let on = r.chance(0.5)
            ar.played(on ? 0x90 : 0x80, n, on ? 100 : 0, hostTime: mach_absolute_time())
            _ = ar.noteIn(on ? 0x90 : 0x80, n, on ? 100 : 0)
        }
        group.leave()
    }
    group.enter()
    Thread.detachNewThread {                                           // main thread: settings
        var r = Rand(6)
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            var s = ar.settings
            s.select(r.pick(Arpeggiator.Mode.allCases)); s.latch = r.chance(0.3); s.bpm = r.double(60, 200)
            s.muted = r.chance(0.2) ? true : nil
            ar.settings = s
            ar.setGridLocked(r.chance(0.5)); ar.setDrumsAudible(r.chance(0.5))
            _ = ar.soundingNotes; _ = ar.currentStep
        }
        group.leave()
    }
    var t = 0.0
    let deadline = Date().addingTimeInterval(1.5)
    while Date() < deadline {                                          // audio thread
        _ = ar.gridForDrums(start: t, frames: 256, hostTime: mach_absolute_time(), sampleRate: 48_000)
        ar.render(sampleTime: t, hostTime: mach_absolute_time(), frames: 256, sampleRate: 48_000) { status, d1, d2, _ in
            if status & 0xF0 == 0x90 && d2 > 0 { sounding[Int(d1)] = true } else if status & 0xF0 == 0x80 { sounding[Int(d1)] = false }
        }
        renders += 1
        t += 256
    }
    group.wait()
    var s = ar.settings; s.enabled = false; ar.settings = s
    ar.render(sampleTime: t, hostTime: mach_absolute_time(), frames: 256, sampleRate: 48_000) { status, d1, _, _ in
        if status & 0xF0 == 0x80 { sounding[Int(d1)] = false }
    }
    check(renders > 1000, "1.5 s of three threads at once: no crash, no deadlock (\(renders) audio cycles)")
    check(!sounding.contains(true), "…and no note left hanging when the ARP is switched off")
}

// MARK: - CAPTURE

func stressCaptureRings() {
    section("Stress · CAPTURE: rings, odd buffers, overflow, a reader racing the writer")
    let abl = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(abl.unsafeMutablePointer) }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 4096), rr = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    defer { l.deallocate(); rr.deallocate() }
    do {
        // odd buffer sizes, 3 laps of the ring: the 2 minutes always intact, sample for sample
        let rec = CaptureRecorder(sampleRate: 1000)
        var r = Rand(9)
        var total = 0, broken = 0, snaps = 0
        while total < 420_000 {
            let n = r.int(1..<700)
            for i in 0..<n { l[i] = Float(total + i); rr[i] = -Float(total + i) }
            abl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: l)
            abl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: rr)
            rec.cycleBegin()
            rec.writeInstrument(abl.unsafeMutablePointer, frames: n, silent: false)
            rec.cycleEnd(frames: n)
            total += n
            if r.chance(0.03), let s = rec.snapshot([.instrument]), let a = s.instrument {
                snaps += 1
                if a.l.last != Float(total - 1) || a.l.count != min(total, 120_000) { broken += 1; continue }
                for i in 1..<a.l.count where a.l[i] != a.l[i - 1] + 1 || a.r[i] != -a.l[i] { broken += 1; break }
            }
        }
        check(snaps > 20 && broken == 0, "\(snaps) captures during 7 minutes of odd-sized buffers (3 laps of the ring): every one intact (\(broken) broken)")
    }
    do {
        // MIDI overflow: far more events than the ring holds — the newest are kept, in order
        let rec = CaptureRecorder(sampleRate: 1000)
        for k in 0..<(CaptureRecorder.eventCapacity + 50_000) {
            rec.recordPlayed(0xD0, UInt8(k % 128), 0, length: 2)                // aftertouch stream
            if k % 64 == 0 { rec.cycleBegin(); rec.cycleEnd(frames: 1) }
        }
        rec.cycleBegin(); rec.cycleEnd(frames: 1)
        let s = rec.snapshot([.midiPlayed])
        let ev = s?.midiPlayed ?? []
        let ordered = zip(ev, ev.dropFirst()).allSatisfy { $0.frame <= $1.frame }
        check(ev.count <= CaptureRecorder.eventCapacity && ev.count > 100_000 && ordered,
              "\(CaptureRecorder.eventCapacity + 50_000) MIDI events (aftertouch flood): the newest \(ev.count) kept, in order")
    }
    do {
        // a capture taken while the audio thread keeps writing: never a torn read
        let rec = CaptureRecorder(sampleRate: 8000)
        let done = DispatchSemaphore(value: 0)
        var writerTotal = 0
        Thread.detachNewThread {
            let wl = UnsafeMutablePointer<Float>.allocate(capacity: 256), wr = UnsafeMutablePointer<Float>.allocate(capacity: 256)
            let wabl = AudioBufferList.allocate(maximumBuffers: 2)
            let deadline = Date().addingTimeInterval(1.5)
            var total = 0
            while Date() < deadline {
                for i in 0..<256 { wl[i] = Float(total + i); wr[i] = Float(total + i) }
                wabl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 1024, mData: wl)
                wabl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 1024, mData: wr)
                rec.cycleBegin()
                rec.writeInstrument(wabl.unsafeMutablePointer, frames: 256, silent: false)
                rec.writeFX(wabl.unsafeMutablePointer, frames: 256, silent: false)
                rec.cycleEnd(frames: 256)
                total += 256
                usleep(1000)                                   // ≈ 30 × real time
            }
            writerTotal = total
            wl.deallocate(); wr.deallocate(); free(wabl.unsafeMutablePointer)
            done.signal()
        }
        var snaps = 0, torn = 0
        let deadline = Date().addingTimeInterval(1.4)
        while Date() < deadline {
            guard let s = rec.snapshot([.instrument, .instrumentFX]), let a = s.instrument else { continue }
            snaps += 1
            for i in 1..<a.l.count where a.l[i] != a.l[i - 1] + 1 { torn += 1; break }
        }
        done.wait()
        check(snaps > 10 && torn == 0, "\(snaps) captures while the audio thread wrote \(writerTotal) frames: none torn")
    }
}

/// Reads a Standard MIDI File back: header, one track, every event; nil if malformed.
func parseSMF(_ d: [UInt8]) -> (ppq: Int, events: [(tick: Int, bytes: [UInt8])])? {
    guard d.count >= 22, Array(d[0..<4]) == Array("MThd".utf8), d[8] == 0, d[9] == 0, d[11] == 1,
          Array(d[14..<18]) == Array("MTrk".utf8) else { return nil }
    let ppq = Int(d[12]) << 8 | Int(d[13])
    let len = Int(d[18]) << 24 | Int(d[19]) << 16 | Int(d[20]) << 8 | Int(d[21])
    guard 22 + len == d.count else { return nil }
    var i = 22, tick = 0
    var out: [(tick: Int, bytes: [UInt8])] = []
    func varLen() -> Int? {
        var v = 0
        for _ in 0..<4 {
            guard i < d.count else { return nil }
            let b = d[i]; i += 1
            v = v << 7 | Int(b & 0x7F)
            if b < 0x80 { return v }
        }
        return nil
    }
    while i < d.count {
        guard let delta = varLen() else { return nil }
        tick += delta
        guard i < d.count else { return nil }
        let st = d[i]
        guard st >= 0x80 else { return nil }                   // AU Rack never uses running status
        if st == 0xFF {
            guard i + 1 < d.count else { return nil }
            let type = d[i + 1]
            i += 2
            guard let l = varLen(), i + l <= d.count else { return nil }
            out.append((tick, [0xFF, type] + Array(d[i..<(i + l)])))
            i += l
        } else {
            let n = (st & 0xF0 == 0xC0 || st & 0xF0 == 0xD0) ? 2 : 3
            guard st < 0xF0, i + n <= d.count, d[(i + 1)..<(i + n)].allSatisfy({ $0 < 0x80 }) else { return nil }
            out.append((tick, Array(d[i..<(i + n)])))
            i += n
        }
    }
    return (ppq, out)
}

func stressSMF() {
    section("Stress · MIDI files: random content and tempo maps, read back")
    var r = Rand(31)
    var malformed = 0, unbalanced = 0, wrongEnd = 0, wrongLength = 0, files = 0
    for _ in 0..<300 {
        let sr = 48_000.0
        let frames = r.int(10_000..<2_000_000)
        var ev: [CaptureRecorder.MIDIEvent] = []
        var f = 0
        for _ in 0..<r.int(0..<400) {
            f += r.int(0..<6000)
            guard f < frames else { break }
            let ch = UInt8(r.int(0..<3))
            let kind: UInt8 = r.pick([0x80, 0x90, 0x90, 0x90, 0xB0, 0xC0, 0xD0, 0xE0])
            let d1: UInt8 = kind == 0xB0 ? r.pick([1, 7, 64, 64, 120, 121, 123]) : UInt8(r.int(0..<128))
            let d2 = UInt8(r.int(0..<128))
            ev.append(CaptureRecorder.MIDIEvent(frame: f, status: kind | ch, d1: d1, d2: d2, length: kind == 0xC0 || kind == 0xD0 ? 2 : 3))
        }
        var map: [(frame: Int, bpm: Double)] = [(0, r.double(30, 300))]
        var mf = 0
        for _ in 0..<r.int(0..<50) {
            mf += r.int(1..<max(2, frames / 10))
            if mf < frames { map.append((mf, r.double(30, 300))) }
        }
        let data = [UInt8](CaptureRecorder.smf(ev, sampleRate: sr, bpm: map[0].bpm, totalFrames: frames, name: "Stress ✓ · 測試", tempo: map))
        files += 1
        guard let p = parseSMF(data) else { malformed += 1; continue }
        // every note-on released, never a note-off without its note-on
        var on = Set<Int>()
        var ok = true
        for e in p.events where e.bytes[0] < 0xF0 {
            let kind = e.bytes[0] & 0xF0, key = Int(e.bytes[0] & 0x0F) << 7 | Int(e.bytes[1])
            if kind == 0x90 && e.bytes[2] > 0 { if on.contains(key) { ok = false }; on.insert(key) }
            if kind == 0x80 || (kind == 0x90 && e.bytes[2] == 0) { if on.remove(key) == nil { ok = false } }
            if kind == 0xB0 && e.bytes[1] >= 120 { ok = false }                  // housekeeping left out
        }
        if !ok || !on.isEmpty { unbalanced += 1 }
        if p.events.last.map({ $0.bytes.starts(with: [0xFF, 0x2F]) }) != true { wrongEnd += 1 }
        // length in ticks = the tempo map integrated over the capture
        var expectTicks = 0.0
        for (k, seg) in map.enumerated() {
            let end = k + 1 < map.count ? map[k + 1].frame : frames
            expectTicks += Double(end - seg.frame) * seg.bpm / 60 * 960 / sr
        }
        if let last = p.events.last, abs(Double(last.tick) - expectTicks) > 1.5 { wrongLength += 1 }
    }
    check(malformed == 0, "\(files) random MIDI files, Unicode names, up to 50 tempo changes: all well-formed (\(malformed) not)")
    check(unbalanced == 0, "every note-on has its note-off, no orphan note-off, no All Notes Off (\(unbalanced) wrong)")
    check(wrongEnd == 0 && wrongLength == 0, "each file ends with End of Track, exactly at the capture's length in ticks (\(wrongEnd + wrongLength) wrong)")
}

func stressTrimAndFiles() {
    section("Stress · CAPTURE: trimming and writing random captures")
    var r = Rand(55)
    var lengthMismatch = 0, midiOutside = 0, notBars = 0, cases = 0
    for _ in 0..<200 {
        let sr = 1000.0, n = r.int(2000..<60_000), bpm = r.double(60, 200)
        var s = CaptureRecorder.Snapshot(sampleRate: sr, frames: n)
        func noisy() -> (l: [Float], r: [Float]) {
            var a = [Float](repeating: 0, count: n)
            var i = r.int(0..<n)
            while i < n {                                                    // bursts of sound, silences
                let len = r.int(1..<3000)
                for k in i..<min(n, i + len) { a[k] = Float(r.double(-1, 1)) }
                i += len + r.int(0..<8000)
            }
            return (a, a.map { $0 * 0.5 })
        }
        s.instrument = noisy(); s.dry = s.instrument; s.instrumentFX = noisy(); s.drums = r.chance(0.5) ? noisy() : nil
        s.mix = s.instrumentFX
        for _ in 0..<r.int(0..<60) {
            let f = r.int(0..<n), note = UInt8(r.int(40..<90))
            s.midiPlayed.append(CaptureRecorder.MIDIEvent(frame: f, status: 0x90, d1: note, d2: 100, length: 3))
            s.midiPlayed.append(CaptureRecorder.MIDIEvent(frame: min(n - 1, f + r.int(1..<2000)), status: 0x80, d1: note, d2: 0, length: 3))
        }
        s.midiPlayed.sort { $0.frame < $1.frame }
        s.midiArp = s.midiPlayed
        let onBar = r.chance(0.7)
        if r.chance(0.9) { s.grid = [CaptureRecorder.GridPoint(frame: r.int(-5000..<n), beat: r.double(-8, 64), bpm: bpm)] }
        let tracks = CaptureRecorder.Track.allCases
        let t = CaptureRecorder.trimmed(s, tracks: tracks, onBar: onBar, bpm: bpm)
        cases += 1
        for a in [t.instrument, t.instrumentFX, t.drums, t.mix].compactMap({ $0 }) where a.l.count != t.frames || a.r.count != t.frames {
            lengthMismatch += 1
        }
        if (t.midiPlayed + t.midiArp).contains(where: { $0.frame < 0 || $0.frame >= t.frames }) { midiOutside += 1 }
        if onBar, !s.grid.isEmpty, t.frames != n {
            let bar = 4 * sr * 60 / bpm
            let bars = Double(t.frames) / bar
            if abs(bars - bars.rounded()) * bar > 2 { notBars += 1 }
        }
    }
    check(lengthMismatch == 0, "\(cases) random captures trimmed: every audio track exactly as long as the capture (\(lengthMismatch) not)")
    check(midiOutside == 0, "every MIDI event inside the trimmed capture (\(midiOutside) outside)")
    check(notBars == 0, "calé sur la mesure: whole bars, to 2 samples (\(notBars) not)")

    // a WAV written, tempo added, read back: every sample identical, the file still valid
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aurack-stress-\(getpid())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var wavOK = 0, wavBad = 0
    for k in 0..<6 {
        let sr = [44_100.0, 48_000.0, 96_000.0][k % 3]
        let n = r.int(1..<300_000)
        let a = (l: (0..<n).map { _ in Float(r.double(-4, 4)) }, r: (0..<n).map { _ in Float(r.double(-4, 4)) })
        let url = dir.appendingPathComponent("t\(k) · é.wav")
        do {
            try CaptureRecorder.writeWAV(a, sampleRate: sr, to: url)
            try CaptureRecorder.addTempo(to: url, bpm: r.double(30, 300), frames: n, sampleRate: sr)
            let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n))!
            try f.read(into: buf)
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let raw = try Data(contentsOf: url)
            let riff = Int(raw[4]) | Int(raw[5]) << 8 | Int(raw[6]) << 16 | Int(raw[7]) << 24
            let same = Int(buf.frameLength) == n && f.fileFormat.sampleRate == sr
                && (0..<n).allSatisfy { buf.floatChannelData![0][$0] == a.l[$0] && buf.floatChannelData![1][$0] == a.r[$0] }
            if same && riff == size - 8 && raw.range(of: Data("acid".utf8)) != nil { wavOK += 1 } else { wavBad += 1 }
        } catch { wavBad += 1 }
    }
    check(wavBad == 0, "\(wavOK) WAV files (44.1 / 48 / 96 kHz, peaks above 0 dBFS, accented names): read back sample for sample, tempo chunk in, RIFF size right")
}

/// What a plugin can send: digital silence, DC, full scale, NaN, infinity, tiny buffers.
func stressSignalEdges() {
    section("Stress · CAPTURE: extreme signals")
    let n = 48_000
    let zero = (l: [Float](repeating: 0, count: n), r: [Float](repeating: 0, count: n))
    check(CaptureRecorder.isSilent(zero) && CaptureRecorder.noiseGate(zero) == CaptureRecorder.silence, "digital silence: silent, gate at −100 dBFS")
    let tiny = (l: [Float](repeating: 0.5, count: 10), r: [Float](repeating: 0.5, count: 10))
    check(CaptureRecorder.firstSound(tiny) == 0 && CaptureRecorder.lastSound(tiny) == 9, "10-sample signal: found, no crash")
    let empty = (l: [Float](), r: [Float]())
    check(CaptureRecorder.firstSound(empty) == nil && CaptureRecorder.lastSound(empty) == nil, "empty signal: nothing, no crash")
    let dc = (l: [Float](repeating: 0.3, count: n), r: [Float](repeating: 0.3, count: n))
    check(CaptureRecorder.firstSound(dc) == 0, "constant DC (a plugin's offset): counted as sound, not taken for a noise floor")
    var nanL = [Float](repeating: 0, count: n); nanL[100] = .nan; nanL[200] = .infinity; nanL[30_000] = 0.5
    let nan = (l: nanL, r: [Float](repeating: 0, count: n))
    let first = CaptureRecorder.firstSound(nan), last = CaptureRecorder.lastSound(nan)
    check(first != nil && last == 30_000, "NaN and infinity from a broken plugin: no crash, real sound still found (first \(first ?? -1), last \(last ?? -1))")
    // downbeats around negative beats and before the grid point
    let g = [CaptureRecorder.GridPoint(frame: 5000, beat: -2.5, bpm: 120)]          // 500 frames a beat at 1 kHz
    check(CaptureRecorder.downbeat(before: 5000, grid: g, sampleRate: 1000) == 4250 &&
          CaptureRecorder.downbeat(atOrAfter: 5000, grid: g, sampleRate: 1000) == 6250, "bars before beat 0 (pre-roll): downbeats right")
    check(CaptureRecorder.downbeat(before: 100, grid: [CaptureRecorder.GridPoint(frame: 0, beat: 0, bpm: 0)], sampleRate: 1000) == nil,
          "tempo 0 in the grid: no bar, no crash")
}
