import AVFoundation
import os

/// Musical context AU Rack gives its plugins, like a DAW does: tempo, 4/4, beat position and a
/// transport that is always "playing". Synths with their own arpeggiator / sequencer (e.g. the
/// OsTIrus) and tempo-synced effects (delays) then follow AU Rack's tempo and bar grid — the same
/// grid as the ARP and the DRUMS.
final class HostClock {
    private var lock = os_unfair_lock()
    private var bpm = 120.0
    private var beat = 0.0              // beat position at the start of the current render cycle
    private var samplesPerBeat = 22_050.0
    private var started = false

    /// Called on the render thread once per cycle (before the instrument renders).
    func update(bpm: Double, beat: Double, sampleRate: Double) {
        guard os_unfair_lock_trylock(&lock) else { return }
        self.bpm = bpm
        self.beat = max(beat, 0)
        samplesPerBeat = sampleRate * 60 / max(bpm, 1)
        os_unfair_lock_unlock(&lock)
    }

    private func read() -> (bpm: Double, beat: Double, spb: Double) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return (bpm, beat, samplesPerBeat)
    }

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
        au.transportStateBlock = { [unowned self] flags, samplePos, cycleStart, cycleEnd in
            let c = self.read()
            var f: AUHostTransportStateFlags = [.moving]
            if !self.started { f.insert(.changed); self.started = true }
            flags?.pointee = f
            samplePos?.pointee = c.beat * c.spb
            cycleStart?.pointee = 0
            cycleEnd?.pointee = 0
            return true
        }
    }
}
