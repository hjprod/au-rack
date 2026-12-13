import AVFoundation
import os

/// Musical context AU Rack gives its plugins, like a DAW does: tempo, 4/4, beat position and a
/// transport that is always "playing". Synths with their own arpeggiator / sequencer (e.g. the
/// OsTIrus) and tempo-synced effects (delays) then follow AU Rack's tempo and bar grid — the same
/// grid as the ARP and the DRUMS.
final class HostClock {
    // os_unfair_lock must live at a stable address: allocated, not a stored property passed by &.
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var bpm = 120.0
    private var beat = 0.0              // beat position at the start of the current render cycle
    private var samplesPerBeat = 22_050.0
    /// Transport generation, guarded by lock: +1 when the bar grid starts over (AUTOSTART: first
    /// note = beat 1). Each plugin gets the "changed" flag once per generation — the first query,
    /// then after every restart — so a synth's own sequencer or a synced delay starts again on it.
    private var generation = 1

    deinit { lock.deinitialize(count: 1); lock.deallocate() }

    /// Called on the render thread once per cycle (before the instrument renders).
    func update(bpm: Double, beat: Double, sampleRate: Double) {
        guard os_unfair_lock_trylock(lock) else { return }
        // AUTOSTART: the restart cycle sits just before beat 1 (≈ −0.02 beat). Reported as is — like a
        // DAW's pre-roll — so a plugin's own arpeggiator/sequencer starts on beat 1 with the DRUMS,
        // not one cycle early (clamped to 0, it would see beat 1 twice).
        let b = max(beat, -1)
        if b < self.beat - 1e-6 { generation += 1 }        // went back: the grid started over
        self.bpm = bpm
        self.beat = b
        samplesPerBeat = sampleRate * 60 / max(bpm, 1)
        os_unfair_lock_unlock(lock)
    }

    /// Called by the plugins on their render thread. Never waits: if `update` holds the lock at
    /// that instant, the previous cycle's values are returned (one cycle old, a few ms).
    private var cached = (bpm: 120.0, beat: 0.0, spb: 22_050.0)
    private func read() -> (bpm: Double, beat: Double, spb: Double) {
        if os_unfair_lock_trylock(lock) {
            cached = (bpm, beat, samplesPerBeat)
            os_unfair_lock_unlock(lock)
        }
        return cached
    }

    private var cachedGeneration = 1
    private func currentGeneration() -> Int {
        if os_unfair_lock_trylock(lock) { cachedGeneration = generation; os_unfair_lock_unlock(lock) }
        return cachedGeneration
    }

    /// What one plugin has been told already (used only on that plugin's render thread).
    private final class Seen { var generation = 0 }

    /// Installs the host blocks on a plugin (instrument or effect).
    func attach(to au: AUAudioUnit) {
        au.musicalContextBlock = { [unowned self] tempo, num, den, beatPos, offset, downbeat in
            let c = self.read()
            tempo?.pointee = c.bpm
            num?.pointee = 4
            den?.pointee = 4
            beatPos?.pointee = c.beat
            let next = c.beat.rounded(.up)
            offset?.pointee = Int((next == c.beat ? 0 : next - c.beat) * c.spb)
            downbeat?.pointee = (c.beat / 4).rounded(.down) * 4
            return true
        }
        let seen = Seen()                                    // per plugin: each one gets the start
        au.transportStateBlock = { [unowned self] flags, samplePos, cycleStart, cycleEnd in
            let c = self.read()
            var f: AUHostTransportStateFlags = [.moving]
            let g = self.currentGeneration()
            if seen.generation != g { seen.generation = g; f.insert(.changed) }
            flags?.pointee = f
            samplePos?.pointee = c.beat * c.spb
            cycleStart?.pointee = 0
            cycleEnd?.pointee = 0
            return true
        }
    }
}
