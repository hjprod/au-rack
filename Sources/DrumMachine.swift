import AVFoundation
import os

/// Small built-in groove to play trance gates against: synthesized 909-style kick, off-beat open hat
/// and clap, four patterns. Runs on the same tempo and bar grid as the arpeggiator.
/// Its audio goes straight to the master (not through the effects chain).
final class DrumMachine {

    struct Pattern { let name: String; let kick: [Bool]; let hat: [Bool]; let clap: [Bool] }
    private static func steps(_ s: String) -> [Bool] { s.map { $0 == "x" } }
    static let patterns: [Pattern] = [
        Pattern(name: "4/4",    kick: steps("x...x...x...x..."), hat: steps("................"), clap: steps("................")),
        Pattern(name: "4/4+HAT", kick: steps("x...x...x...x..."), hat: steps("..x...x...x...x."), clap: steps("................")),
        Pattern(name: "4/4+CLAP", kick: steps("x...x...x...x..."), hat: steps("................"), clap: steps("....x.......x...")),
        Pattern(name: "FULL",   kick: steps("x...x...x...x..."), hat: steps("..x...x...x...x."), clap: steps("....x.......x...")),
    ]
    static let patternsVersion = 2
    /// v1 order: 4/4, 4/4+HAT, FULL, ROLL (ROLL removed → FULL).
    static let v1Names = ["4/4", "4/4+HAT", "FULL", "FULL"]

    /// Kick pitches offered as notes: E1 … D2 (MIDI 28 … 38).
    static let tuneNotes: [Int] = Array(28...38)
    /// Kick length locked to the tempo, like setting a kick in the mix so its tail ends before
    /// the next hit (no low-end overlap). Detents on musical values, in 16th notes.
    static let decayDivisions: [(sixteenths: Double, label: String, style: String)] = [
        (0.5, "1/32", "click · hard techno"),
        (1, "1/16", "short 909 · techno"),
        (1.5, "1/16.", "909 · tech house"),
        (2, "1/8", "909 · trance, house"),
        (3, "1/8.", "round 909 · deep house"),
        (4, "1/4", "short 808 · boomy"),
        (6, "1/4.", "808 · hip-hop"),
        (8, "1/2", "long 808 · trap"),
    ]

    /// Style the length is typical of (shown after it): "909 · trance, house"…
    static func decayStyle(_ decay: Double) -> String {
        let s = sixteenths(decay)
        return L(decayDivisions.min { abs(log($0.sixteenths / s)) < abs(log($1.sixteenths / s)) }!.style)
    }
    static let levelPresets: [Double] = [0.25, 0.5, 0.7, 0.85, 1.0]
    static func tuneValue(hz: Double) -> Double { (hz - 40) / 35 }
    /// Decay knob 0…1 → kick length 1/32 … 1/2 note (log scale, 1/8 in the middle).
    static func sixteenths(_ decay: Double) -> Double { 0.5 * pow(16, min(max(decay, 0), 1)) }
    static func decayValue(sixteenths s: Double) -> Double { min(max(log(s / 0.5) / log(16), 0), 1) }
    /// Default: 1/8 note (0.25 s at 120 BPM) — tight, the low end is clear before the off-beat.
    static let defaultDecay = decayValue(sixteenths: 2)
    /// Kick length in seconds at a tempo.
    static func kickLength(_ decay: Double, bpm: Double) -> Double { sixteenths(decay) * 15 / max(bpm, 1) }
    /// "1/8 · 0.25 s", or "≈ 1/8 · 0.27 s" off the detents (fine adjustment).
    static func decayLabel(_ decay: Double, bpm: Double) -> String {
        let s = sixteenths(decay)
        let near = decayDivisions.min { abs($0.sixteenths - s) < abs($1.sixteenths - s) }!
        let exact = abs(near.sixteenths - s) < 0.02
        return String(format: "%@%@ · %.2f s", exact ? "" : "≈ ", near.label, kickLength(decay, bpm: bpm))
    }
    static func hz(_ tune: Double) -> Double { 40 + 35 * tune }        // 40 … 75 Hz
    static func hz(midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    /// Scientific pitch (A4 = 440 Hz, middle C = C4; Logic calls it C3).
    static func noteName(_ midi: Int) -> String { names[((midi % 12) + 12) % 12] + "\(midi / 12 - 1)" }
    /// "55.0 Hz (A1)", or "57.3 Hz (A1 +71 c)" between two notes.
    static func tuneLabel(_ tune: Double) -> String {
        let f = hz(tune)
        let m = 69 + 12 * log2(f / 440)
        let n = Int(m.rounded())
        let cents = Int(((m - Double(n)) * 100).rounded())
        let note = noteName(n) + (abs(cents) >= 5 ? String(format: " %+d c", cents) : "")
        return String(format: "%.1f Hz (%@)", f, note)
    }
    static let decayScaleVersion = 3          // 3: decay = kick length locked to the tempo

    struct Settings: Codable, Equatable {
        var enabled = false
        var pattern = 0          // 4/4 (kick only)
        var tune = 0.4286        // 0…1 → 40…75 Hz (default 55 Hz = A1)
        var decay = DrumMachine.defaultDecay   // 0…1 → kick length 1/32 … 1/2 note (default 1/8)
        var level = 0.7          // 0…1
        var patternsVersion: Int? = DrumMachine.patternsVersion
        /// IN switch off: silent, but the groove keeps running on the bar grid.
        var muted: Bool? = nil
        /// nil: decay saved on the old 0.15…0.8 s scale.
        var decayScale: Int? = DrumMachine.decayScaleVersion

        /// Settings saved with the first pattern list: find the same groove by name.
        mutating func migrate() {
            if patternsVersion == nil {
                let name = DrumMachine.v1Names.indices.contains(pattern) ? DrumMachine.v1Names[pattern] : "4/4+HAT"
                pattern = DrumMachine.patterns.firstIndex { $0.name == name } ?? 1
            }
            patternsVersion = DrumMachine.patternsVersion
            if decayScale != DrumMachine.decayScaleVersion {   // old seconds scales → new default (1/8)
                decay = DrumMachine.defaultDecay
                decayScale = DrumMachine.decayScaleVersion
            }
        }
    }

    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var s = Settings()
    private let arp: Arpeggiator
    private var sourceNode: AVAudioSourceNode?
    private var sr = 48000.0

    // render state (render thread only)
    private var kickT = -1.0, hatT = -1.0, clapT = -1.0     // seconds since trigger, < 0 = silent
    private var kickPhase = 0.0
    private var hp = 0.0, hpIn = 0.0, bp1 = 0.0, bp2 = 0.0
    private var rng: UInt32 = 0x9E3779B9
    private var lastStep = -1
    private var currentStepValue = -1
    private var muteGain = 1.0
    private var wasEnabled = false                               // 5 ms ramp, no click on mute / unmute
    // Last values read under a lock. The display reads the same locks many times a second: when a
    // render cycle finds one taken, it carries on with these instead of rendering a silent buffer.
    private var lastSettings = Settings()
    /// Called on the render thread after each buffer (CAPTURE). Set once, before the engine starts.
    var onRendered: ((UnsafeMutablePointer<AudioBufferList>, Int, Bool) -> Void)?
    private var lastGrid: (bpm: Double, origin: Double, waiting: Bool)?
    /// 16th steps played since the start (render thread; read by the tests).
    private(set) var stepsFired = 0
    /// Latency of the instrument + effects chain (frames): the DRUMS are played that much later, so
    /// they come out with the instrument's sound (set from the main thread, read by the render).
    var latencyFrames = 0.0

    init(arp: Arpeggiator) { self.arp = arp }
    deinit { lock.deinitialize(count: 1); lock.deallocate() }

    private func withLock<T>(_ f: () -> T) -> T { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return f() }

    var settings: Settings {
        get { withLock { s } }
        set { withLock { s = newValue } }
    }
    var isOn: Bool { withLock { s.enabled } }
    /// 16-step position for the display (-1 when off).
    var currentStep: Int { withLock { s.enabled ? currentStepValue : -1 } }

    /// Source node at the engine's format (a new one if the sample rate changed).
    func node(format: AVAudioFormat) -> AVAudioSourceNode {
        if let n = sourceNode, sr == format.sampleRate { return n }
        sr = format.sampleRate
        let n = makeNode(format)
        sourceNode = n
        return n
    }

    private func makeNode(_ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [unowned self] isSilence, ts, frames, abl in
            let r = self.render(isSilence: isSilence, sampleTime: ts.pointee.mSampleTime, hostTime: ts.pointee.mHostTime,
                                frames: Int(frames), abl: abl)
            self.onRendered?(abl, Int(frames), isSilence.pointee.boolValue)
            return r
        }
    }

    /// Steps fall between samples (132 BPM at 48 kHz: one every 5454.55 samples). The previous
    /// buffer played every step up to its last sample (sampleTime − 1); a step that fell in the
    /// fraction of a sample between that and this buffer's start is played now, at its first sample.
    /// (Rounding up from sampleTime skipped it: one silent step every few bars off 120 BPM.)
    static func firstUnplayedStep(sampleTime: Double, origin: Double, step: Double) -> Double {
        ((sampleTime - 1 - origin) / step).rounded(.down) + 1
    }

    private func noise() -> Double {
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
        return Double(Int32(bitPattern: rng)) / Double(Int32.max)
    }

    func render(isSilence: UnsafeMutablePointer<ObjCBool>, sampleTime: Double, hostTime: UInt64,
                        frames: Int, abl: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        func silence() -> OSStatus {
            for b in buffers { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            isSilence.pointee = true
            return noErr
        }
        if os_unfair_lock_trylock(lock) { lastSettings = s; os_unfair_lock_unlock(lock) }
        let st = lastSettings
        if !st.enabled {
            kickT = -1; hatT = -1; clapT = -1
            wasEnabled = false
            return silence()
        }
        // switched on (e.g. a session opened with DRUMS muted): start at the right gain, no ramp
        // from the previous state — a muted start used to let 5 ms of the first kick through
        if !wasEnabled { muteGain = st.muted == true ? 0 : 1; wasEnabled = true }
        if let g = arp.gridForDrums(start: sampleTime, frames: frames, hostTime: hostTime, sampleRate: sr) { lastGrid = g }
        guard let grid = lastGrid else { return silence() }
        if grid.waiting {                                   // AUTOSTART: first kick on the first note
            kickT = -1; hatT = -1; clapT = -1
            return silence()
        }

        let dt = 1 / sr
        let sps16 = sr * 60 / grid.bpm / 4
        let pat = DrumMachine.patterns[min(max(st.pattern, 0), DrumMachine.patterns.count - 1)]
        let baseF = DrumMachine.hz(st.tune)
        // envelope time constant: the kick ends (faded) at 3× it = the chosen note length
        let kickDecay = DrumMachine.kickLength(st.decay, bpm: grid.bpm) / 3
        let gain = st.level * st.level * 0.9
        let muteTarget: Double = st.muted == true ? 0 : 1
        let muteStep = dt / 0.005

        // first step not played yet, on the shared bar grid
        let origin = grid.origin + latencyFrames
        // never a step before beat 1 (a grid just restarted, latency longer than a 16th)
        let k0 = max(0, DrumMachine.firstUnplayedStep(sampleTime: sampleTime, origin: origin, step: sps16))
        var boundary = origin + k0 * sps16
        var stepIdx = Int(k0)

        let ch = buffers.count
        for i in 0..<frames {
            let t = sampleTime + Double(i)
            if t >= boundary {
                let step = ((stepIdx % 16) + 16) % 16
                if pat.kick[step] { kickT = 0; kickPhase = 0 }
                if pat.hat[step] { hatT = 0 }
                if pat.clap[step] { clapT = 0 }
                lastStep = step
                stepsFired += 1
                stepIdx += 1
                boundary += sps16
            }
            var out = 0.0
            if kickT >= 0 {
                let f = baseF * (1 + 3.2 * exp(-kickT * 38))
                kickPhase += 2 * .pi * f * dt
                var k = sin(kickPhase) * exp(-kickT / kickDecay)
                // tail closed off between 2× and 3× the decay (raised-cosine fade): the body is
                // unchanged, but the kick really ends instead of ringing at −30 dB into the next one
                if kickT > 2 * kickDecay {
                    let u = min((kickT - 2 * kickDecay) / kickDecay, 1)
                    k *= 0.5 * (1 + cos(.pi * u))
                }
                if kickT < 0.002 { k += noise() * 0.35 * (1 - kickT / 0.002) }   // click
                out += tanh(k * 1.6) * 0.9
                kickT += dt
                if kickT > kickDecay * 3 { kickT = -1 }
            }
            if hatT >= 0 || clapT >= 0 {
                let n = noise()
                if hatT >= 0 {
                    // one-pole high-pass ~7 kHz
                    let a = exp(-2 * .pi * 7000 * dt)
                    hp = a * (hp + n - hpIn); hpIn = n
                    out += hp * 0.32 * exp(-hatT / 0.11)
                    hatT += dt
                    if hatT > 0.7 { hatT = -1 }
                }
                if clapT >= 0 {
                    // three quick bursts then a short tail, band-passed around 1.2 kHz
                    let burst: Double = clapT < 0.03 ? (fmod(clapT, 0.01) < 0.004 ? 1 : 0.15) : exp(-(clapT - 0.03) / 0.12)
                    let a1 = exp(-2 * .pi * 800 * dt), a2 = exp(-2 * .pi * 2400 * dt)
                    bp1 = a1 * bp1 + (1 - a1) * n
                    bp2 = a2 * bp2 + (1 - a2) * n
                    out += (bp2 - bp1) * 1.4 * burst
                    clapT += dt
                    if clapT > 0.9 { clapT = -1 }
                }
            }
            muteGain += min(max(muteTarget - muteGain, -muteStep), muteStep)
            let v = Float(out * gain * muteGain)
            for c in 0..<ch {
                buffers[c].mData?.assumingMemoryBound(to: Float.self)[i] = v
            }
        }
        if os_unfair_lock_trylock(lock) { currentStepValue = lastStep; os_unfair_lock_unlock(lock) }
        isSilence.pointee = false
        return noErr
    }
}
