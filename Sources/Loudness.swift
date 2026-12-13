import Foundation

/// MAKE-UP ADVICE — loudness of "Instrument + FX" (ITU-R BS.1770 / EBU R128: K-weighting, 400 ms
/// blocks, absolute and relative gates) over the last minute of playing, measured BEFORE the
/// make-up gain. The advice is the make-up that brings it to the target: every session then comes
/// out at the same loudness.
///
/// Target −18 LUFS: perceived loudness, not a dBFS level. BS.1770 is calibrated so that a stereo
/// 1 kHz sine at −18 dBFS (the EBU R68 alignment level, 0 VU) reads −18 LUFS; on real sounds the
/// K-weighting makes bright timbres read louder and dark ones softer, so the RMS level in dBFS
/// sits within a few dB of −18. That leaves room above the average for peaks, so the 0 dBFS
/// limiter stays out of the way, and a capture dropped into a DAW sits at a mixing level.
///
/// Fed from the main thread with what the capture ring recorded since the last call (no work on
/// the audio thread). Silence and pauses do not count (gates), so stopping to think does not
/// pull the advice up.
final class LoudnessMeter {
    static let target = -18.0
    static let windowSeconds = 60.0
    /// Below this much gated playing (seconds), no advice yet.
    static let minimumSeconds = 5.0

    private(set) var sampleRate: Double
    // K-weighting: high shelf (+4 dB above ~1.7 kHz) then high-pass (~38 Hz), per channel
    private var shelf: Biquad, highPass: Biquad
    private var shelfR: Biquad, highPassR: Biquad
    // 100 ms sub-blocks: K-weighted power (L + R), make-up removed
    private var sub = [Double]()
    private var acc = 0.0, accCount = 0
    private let subLength: Int

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        (shelf, highPass) = LoudnessMeter.kWeighting(sampleRate)
        (shelfR, highPassR) = LoudnessMeter.kWeighting(sampleRate)
        subLength = max(1, Int((sampleRate / 10).rounded()))
    }

    /// New audio: `gainDB` = the make-up applied to it (removed from the measure).
    func feed(l: [Float], r: [Float], gainDB: Float) {
        let undo = pow(10, -Double(gainDB) / 10)                 // power
        for i in 0..<min(l.count, r.count) {
            let a = highPass.run(shelf.run(Double(l[i])))
            let b = highPassR.run(shelfR.run(Double(r[i])))
            let p = a * a + b * b
            if p.isFinite { acc += p }
            accCount += 1
            if accCount == subLength {
                sub.append(acc / Double(subLength) * undo)
                acc = 0; accCount = 0
            }
        }
        let keep = Int(LoudnessMeter.windowSeconds * 10)
        if sub.count > keep + 512 { sub.removeFirst(sub.count - keep) }
    }

    func reset() { sub.removeAll(); acc = 0; accCount = 0 }

    /// Integrated loudness (LUFS) of the window, before make-up; nil until enough playing.
    var loudness: Double? {
        let s = sub.suffix(Int(LoudnessMeter.windowSeconds * 10))
        guard s.count >= 4 else { return nil }
        let a = Array(s)
        var blocks = [Double]()                                   // 400 ms, 75 % overlap
        blocks.reserveCapacity(a.count)
        for i in 3..<a.count { blocks.append((a[i - 3] + a[i - 2] + a[i - 1] + a[i]) / 4) }
        func lufs(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-30)) }
        let absGated = blocks.filter { lufs($0) > -70 }
        guard Double(absGated.count) / 10 >= LoudnessMeter.minimumSeconds else { return nil }
        let rel = lufs(absGated.reduce(0, +) / Double(absGated.count)) - 10
        let gated = absGated.filter { lufs($0) > rel }
        guard !gated.isEmpty else { return nil }
        return lufs(gated.reduce(0, +) / Double(gated.count))
    }

    /// Make-up (dB) bringing the measured loudness to the target, whatever the knob's range.
    var needed: Float? { loudness.map { Float(LoudnessMeter.target - $0) } }

    /// The same, within the knob's range (−12…+24 dB): what ⌥-click applies.
    var advice: Float? { needed.map { min(max($0, -12), 24) } }

    // MARK: K-weighting (BS.1770, the coefficients recomputed for any sample rate)

    struct Biquad {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0
        init(_ b0: Double, _ b1: Double, _ b2: Double, _ a1: Double, _ a2: Double) {
            (self.b0, self.b1, self.b2, self.a1, self.a2) = (b0, b1, b2, a1, a2)
        }
        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    static func kWeighting(_ fs: Double) -> (Biquad, Biquad) {
        // stage 1: high shelf
        var f0 = 1681.974450955533, q = 0.7071752369554196
        let g = 3.999843853973347
        var k = tan(.pi * f0 / fs)
        let vh = pow(10, g / 20), vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        let shelf = Biquad((vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                           2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        // stage 2: high-pass (RLB)
        f0 = 38.13547087602444; q = 0.5003270373238773
        k = tan(.pi * f0 / fs)
        a0 = 1 + k / q + k * k
        let hp = Biquad(1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        return (shelf, hp)
    }
}
