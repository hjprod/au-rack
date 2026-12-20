import AVFoundation
import os
import AudioToolbox
import CoreAudio
import CoreMIDI

// MARK: - Slot

final class Slot {
    let unit: AVAudioUnit
    let component: AudioComponentDescription
    /// Host-side bypass: the effect is routed around in the audio graph (works with any plugin).
    var bypassed = false
    /// Hardware themes: the turn of this module's screws, drawn when the plugin is loaded
    /// (a new instrument or effect = new screws; the same one keeps them, moved or redrawn).
    let screwSalt = UInt64.random(in: 1...UInt64.max)

    /// Host-side dry/wet: 1 = series (as before), < 1 = parallel (dry signal blended in).
    var mix: Float = 1
    // Parallel path: input → [effect → wetGain] + [dryDelay → dryGain] → sum
    let wetGain = AVAudioMixerNode()
    let dryGain = AVAudioMixerNode()
    let sum = AVAudioMixerNode()
    let dryDelay = AVAudioUnitDelay()
    var latencyObserver: NSKeyValueObservation?

    /// Plugin latency (s) applied to the dry path so both paths stay aligned (no comb filtering).
    var latency: TimeInterval { max(0, unit.auAudioUnit.latency) }

    /// Target gains: bypassed = dry only (the dry path already carries the latency compensation,
    /// so bypassing never shifts the timing).
    private var targetWet: Float { bypassed ? 0 : mix }
    private var targetDry: Float { bypassed ? 1 : 1 - mix }

    func applyMix() {
        wetGain.outputVolume = targetWet
        dryGain.outputVolume = targetDry
    }

    /// Short crossfade (~30 ms) to the target gains: no click when bypassing.
    private var rampID = 0      // a newer ramp cancels the steps of an older one (fast double clicks)

    func rampMix() {
        rampID += 1
        let id = rampID
        let w0 = wetGain.outputVolume, d0 = dryGain.outputVolume
        let w1 = targetWet, d1 = targetDry
        let steps = 8
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(4 * i)) { [weak self] in
                guard let self, self.rampID == id else { return }
                let t = Float(i) / Float(steps)
                self.wetGain.outputVolume = w0 + (w1 - w0) * t
                self.dryGain.outputVolume = d0 + (d1 - d0) * t
            }
        }
    }

    init(unit: AVAudioUnit) {
        self.unit = unit
        self.component = unit.audioComponentDescription
    }
    var name: String { unit.name }
    var manufacturer: String { unit.manufacturerName }

    /// Matching AU component (used for categories)
    lazy var auComponent: AVAudioUnitComponent? = {
        var d = component
        d.componentFlags = 0
        d.componentFlagsMask = 0
        return AVAudioUnitComponentManager.shared().components(matching: d).first
    }()

    lazy var categoryIDs: Set<String> = auComponent.map { PluginCategories.categories(for: $0) } ?? []
}

enum RackError: LocalizedError {
    case instantiate(String)
    case format(String)
    var errorDescription: String? {
        switch self {
        case .instantiate(let n): return LF("Unable to load “%@”.", n)
        case .format(let n): return LF("“%@” does not accept stereo (mono-only or multi-bus plugins are not supported).", n)
        }
    }
}

struct OutputDevice { let id: AudioDeviceID; let name: String }

// MARK: - Session

struct SavedUnit: Codable {
    var type: UInt32
    var subType: UInt32
    var manufacturer: UInt32
    var name: String
    var state: Data?
    var bypassed: Bool
    var mix: Float? = nil      // optional: sessions saved before 1.1 load as 100 % (series)

    var description: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subType,
                                  componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)
    }
}

struct RackSession: Codable {
    var instrument: SavedUnit?
    var effects: [SavedUnit]
    var volume: Float
    var arp: Arpeggiator.Settings? = nil   // optional: sessions saved before 1.2
    var drums: DrumMachine.Settings? = nil
    var makeup: Float? = nil               // make-up gain at the end of the chain, dB
    var buffer: UInt32? = nil              // buffer size (samples) the session was played with
}

// MARK: - DSP load

/// Audio load = time spent rendering a buffer / duration of that buffer (what "CPU" means for
/// dropouts: above ~90 % the next buffer may come too late). Measured around the output unit's render.
final class LoadMeter {
    var sampleRate = 48000.0
    private var started: UInt64 = 0
    private var peak = 0.0
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private static let timebase: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom) / 1e9
    }()

    func pre() { started = mach_absolute_time() }
    func post(frames: UInt32) {
        guard started != 0, frames > 0 else { return }
        let dt = Double(mach_absolute_time() - started) * LoadMeter.timebase
        let load = dt / (Double(frames) / sampleRate)
        if os_unfair_lock_trylock(lock) { peak = max(peak, load); os_unfair_lock_unlock(lock) }
    }
    /// Highest load since the previous call (0…1+), then reset.
    func read() -> Double {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        let v = peak; peak = 0; return v
    }
}

// MARK: - AudioRack

final class AudioRack {
    static let shared = AudioRack()

    /// Arpeggiator / trance gate between the MIDI input and the instrument.
    let arp = Arpeggiator()
    /// Built-in kick / hat / clap on the arpeggiator's tempo and bar grid (straight to the master).
    lazy var drums = DrumMachine(arp: arp)
    private var drumNode: AVAudioSourceNode?
    let loadMeter = LoadMeter()
    private var loadMeterInstalled = false
    /// CAPTURE: the last 2 minutes, always kept (see CaptureRecorder).
    let capture = CaptureRecorder()
    /// Transparent node right after the instrument, where the "Instrument" capture is taken
    /// (Apple unit: its render notifications are reliable, whatever the instrument's format).
    let instTapNode = AVAudioUnitEQ(numberOfBands: 0)
    /// Stands in for the instrument when there is none: effects loaded on their own still get
    /// rendered (silence in). Unrendered, some (Soundtoys) never apply their own UI's changes and
    /// fill up their message queue ("Too many parameters in process").
    let silenceNode = AVAudioSourceNode { isSilence, _, frames, abl in
        isSilence.pointee = true
        for b in UnsafeMutableAudioBufferListPointer(abl) {
            if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) }
        }
        return noErr
    }
    private var captureTapsInstalled = false
    private var arpObserverToken: Int?
    private weak var arpObservedAU: AUAudioUnit?

    let engine = AVAudioEngine()
    private(set) var instrument: Slot?
    private(set) var effects: [Slot] = []
    private(set) var currentDevice: AudioDeviceID = 0

    var onChange: (() -> Void)?
    var onMIDIActivity: (() -> Void)?

    private let midiLock = NSLock()

    /// Last value of each controller received from the keyboard (key = channel << 8 | CC number)
    /// and last pitch bend per channel. Replayed to the instrument after every engine restart
    /// (buffer size, output device, sample rate…), which some plugins answer with a reset: a sustain
    /// pedal still held, the mod wheel or the expression pedal would otherwise be lost. Guarded by midiLock.
    private var ccState: [UInt16: UInt8] = [:]
    private var bendState: [UInt8: (UInt8, UInt8)] = [:]
    /// Controllers that hold a position. Left out: bank select (0, 32), data entry and RPN/NRPN
    /// (6, 38, 96–101: replaying them alone would write a wrong parameter) and channel mode (120–127).
    private static let replayedCCs: Set<UInt8> = Set((1...119).map { UInt8($0) }).subtracting([32, 6, 38, 96, 97, 98, 99, 100, 101])

    private func recordController(_ status: UInt8, _ d1: UInt8, _ d2: UInt8) {
        let ch = status & 0x0F
        switch status & 0xF0 {
        case 0xB0:
            if d1 == 121 {                                   // Reset All Controllers
                ccState = ccState.filter { UInt8($0.key >> 8) != ch }
                bendState[ch] = nil
            } else if AudioRack.replayedCCs.contains(d1) {
                ccState[UInt16(ch) << 8 | UInt16(d1)] = d2
            }
        case 0xE0:
            bendState[ch] = (d1, d2)
        default: break
        }
    }

    /// Sends the controllers' current positions to the instrument again (see ccState).
    private func replayControllers() {
        midiLock.lock()
        let ccs = ccState, bends = bendState
        midiLock.unlock()
        for (key, v) in ccs.sorted(by: { $0.key < $1.key }) {
            deliverMIDI(0xB0 | UInt8(key >> 8), UInt8(key & 0x7F), v)
        }
        for (ch, b) in bends { deliverMIDI(0xE0 | ch, b.0, b.1) }
    }
    private var midiBlock: AUScheduleMIDIEventBlock?
    private var midiInstrument: AVAudioUnitMIDIInstrument?
    private var midiClient = MIDIClientRef()
    private var midiPort = MIDIPortRef()
    private var connectedSources: [MIDIEndpointRef] = []
    /// MIDI sources disabled by the user (by name), and channel filter (0 = omni, 1…16).
    private(set) var disabledSourceNames: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "midi.disabledSources") ?? [])
    private var channelFilter: Int = UserDefaults.standard.integer(forKey: "midi.channel")
    private static let immediate = AUEventSampleTime(bitPattern: 0xFFFF_FFFF_0000_0000)

    // Meters (peaks since last read) and active notes (mini keyboard)
    private let meterLock = NSLock()
    private var peakL: Float = 0
    private var peakR: Float = 0
    private var notesOn = [Bool](repeating: false, count: 128)
    private var lastMIDITime: TimeInterval = 0

    private init() {
        _ = engine.mainMixerNode
        engine.mainMixerNode.outputVolume = 0.8
        engine.attach(makeupNode)
        engine.attach(limiter)
        engine.attach(instTapNode)
        engine.attach(silenceNode)
        let cap = capture
        drums.onRendered = { abl, frames, silent in cap.writeDrums(abl, frames: frames, silent: silent) }
        currentDevice = AudioRack.defaultOutputDevice()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                               object: engine, queue: .main) { [weak self] _ in
            self?.scheduleSettle(fullReset: false)
        }
        setupMIDI()
        followSystemOutput()
        applySavedBufferSize()
        rewire()
        watchDeviceList()
        DispatchQueue.main.async { [weak self] in self?.restorePreferredOutput() }
    }

    /// Rate of the device the sound goes to. Read from the device itself: right after a device
    /// switch the output node can still report the previous device's rate (48 k → 44.1 k).
    var sampleRate: Double {
        let dev = AudioRack.nominalSampleRate(AudioRack.realOutputDevice(currentDevice))
        if dev > 0 { return dev }
        let sr = engine.outputNode.outputFormat(forBus: 0).sampleRate
        return sr > 0 ? sr : 48000
    }

    static func nominalSampleRate(_ id: AudioDeviceID) -> Double {
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard id != 0, AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate) == noErr else { return 0 }
        return rate
    }

    /// Rate the graph (plugins included) was last prepared at.
    private var renderRate: Double = 0

    var stereoFormat: AVAudioFormat {
        AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    }

    // MARK: Graph

    /// Helper nodes of parallel effects currently attached to the engine.
    private var helperNodes: [AVAudioNode] = []
    /// Tempo / beat position / transport for the plugins (their own arps and synced delays).
    let hostClock = HostClock()

    /// Make-up gain at the end of the chain (after the last effect, before the drums are mixed in),
    /// −12…+24 dB — for plugin chains that come out low (as a +12 dB gain plug-in in Logic) or too hot.
    let makeupNode = AVAudioUnitEQ(numberOfBands: 0)
    var makeupDB: Float = 0 { didSet { makeupNode.globalGain = min(max(makeupDB, -12), 24) } }

    /// Safety limiter at the very end (after master volume and drums): Apple's peak limiter,
    /// output never above 0 dBFS. Transparent as long as nothing goes over.
    let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))

    /// Instrument -> FX1 -> FX2 -> ... -> mainMixer -> output.
    /// Each active effect is a parallel stage (MIX = wet/dry balance):
    ///   prev ─┬─ effect ── wetGain ─┐
    ///         └─ dryDelay ─ dryGain ─┴─ sum ─ next
    func rewire(notify: Bool = true, fullReset: Bool = false) {
        engine.stop()
        let all: [AVAudioNode] = (instrument.map { [$0.unit] } ?? []) + effects.map { $0.unit }
        for node in all { engine.disconnectNodeOutput(node) }
        for n in helperNodes { engine.detach(n) }
        helperNodes = []
        for e in effects { e.unit.auAudioUnit.shouldBypassEffect = false; e.latencyObserver = nil }
        for node in all + [makeupNode, limiter, instTapNode] { ensureMaxFrames(node.auAudioUnit) }
        for node in all { hostClock.attach(to: node.auAudioUnit) }
        engine.disconnectNodeInput(engine.mainMixerNode)
        engine.disconnectNodeOutput(makeupNode)
        engine.disconnectNodeOutput(instTapNode)
        engine.disconnectNodeInput(instTapNode)
        engine.disconnectNodeOutput(silenceNode)
        let fmt = stereoFormat
        // Output on a device at another rate (M4 48 kHz → MacBook speakers 44.1 kHz): the plugins
        // are still prepared for the old rate and refuse the new format, so the engine stays silent.
        // Release their render resources so they are prepared again at the new rate.
        if fullReset || (renderRate > 0 && fmt.sampleRate != renderRate) {
            NSLog("AURack: plugins prepared again (\(renderRate) → \(fmt.sampleRate) Hz\(fullReset ? ", full reset" : ""))")
            for node in all + [makeupNode, limiter, instTapNode] { node.auAudioUnit.deallocateRenderResources() }
            engine.reset()
        }
        renderRate = fmt.sampleRate
        capture.prepare(sampleRate: fmt.sampleRate)      // engine stopped: new rings if the rate changed

        // Each stage: where the previous signal must go, and the node it leaves from.
        var stages: [(inputs: [AVAudioConnectionPoint], output: AVAudioNode)] = []
        if let i = instrument {
            engine.connect(i.unit, to: instTapNode, format: fmt)
            stages.append((inputs: [], output: instTapNode))
        } else if !effects.isEmpty {
            engine.connect(silenceNode, to: instTapNode, format: fmt)   // effects alone: still rendered
            stages.append((inputs: [], output: instTapNode))
        }
        // Bypassed effects stay in the chain; their wet gain is 0 (see Slot.applyMix).
        for e in effects {
            // Bypassed effects stay in the graph (dry gain 1, wet gain 0): toggling IN is instant.
            // Always built as a parallel stage: moving MIX only changes two gains, never the graph
            // (no dropout, no engine restart). At 100 % the dry gain is 0 → identical to series.
            for n in [e.wetGain, e.dryGain, e.sum, e.dryDelay] as [AVAudioNode] { engine.attach(n) }
            helperNodes += [e.wetGain, e.dryGain, e.sum, e.dryDelay]
            configureDelay(e)
            e.applyMix()
            engine.connect(e.unit, to: e.wetGain, format: fmt)
            engine.connect(e.dryDelay, to: e.dryGain, format: fmt)
            engine.connect(e.wetGain, to: e.sum, fromBus: 0, toBus: 0, format: fmt)
            engine.connect(e.dryGain, to: e.sum, fromBus: 0, toBus: 1, format: fmt)
            stages.append((inputs: [AVAudioConnectionPoint(node: e.unit, bus: 0),
                                    AVAudioConnectionPoint(node: e.dryDelay, bus: 0)], output: e.sum))
            // The plugin may change its latency (oversampling, lookahead…): follow it.
            e.latencyObserver = e.unit.auAudioUnit.observe(\.latency) { [weak self, weak e] _, _ in
                DispatchQueue.main.async { if let self, let e { self.configureDelay(e); self.updateDrumsLatency() } }
            }
        }
        instrument?.latencyObserver = instrument?.unit.auAudioUnit.observe(\.latency) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateDrumsLatency() }
        }
        updateDrumsLatency()
        for (a, b) in zip(stages, stages.dropFirst()) {
            engine.connect(a.output, to: b.inputs, fromBus: 0, format: fmt)
        }
        if let last = stages.last {
            // chain → make-up gain → mixer (bus 0); drums join on bus 1, after the make-up gain
            engine.connect(last.output, to: makeupNode, fromBus: 0, toBus: 0, format: fmt)
            engine.connect(makeupNode, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: fmt)
        }
        // mixer (master volume) → limiter (0 dBFS) → output
        engine.connect(engine.mainMixerNode, to: limiter, format: fmt)
        engine.connect(limiter, to: engine.outputNode, format: fmt)
        let dn = drums.node(format: fmt)
        if dn !== drumNode {
            if let old = drumNode { engine.detach(old) }
            engine.attach(dn)
            drumNode = dn
        }
        engine.connect(dn, to: engine.mainMixerNode, fromBus: 0, toBus: 1, format: fmt)
        installMeterTap()
        installLoadMeter()
        installCaptureTaps()
        engine.prepare()
        do { try engine.start() } catch {
            // Second chance: release every unit's render resources and prepare again from scratch
            // (a format left over from the previous device is the usual cause).
            NSLog("AURack: engine start failed: \(error) — retrying with fresh render resources")
            for node in all + [makeupNode, limiter, instTapNode] { node.auAudioUnit.deallocateRenderResources() }
            engine.reset()
            engine.prepare()
            do { try engine.start() } catch { NSLog("AURack: engine start failed again: \(error)") }
        }
        refreshMIDITarget()
        // Pedals and wheels still where the player left them (a restart can reset the plugin).
        // Sent twice: a device that takes a while to start (USB interface) can still reset the
        // plugin after the first one. Sending a pedal position twice is harmless.
        for delay in [0.15, 0.6, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.replayControllers() }
        }
        if notify { onChange?() }
    }

    // MARK: Output switch, debounced

    /// A device switch fires several events within a few hundred ms (system default-device listener,
    /// one or more AVAudioEngineConfigurationChange). Restarting on each one raced with the device
    /// still coming up: silence on the new device, pedal lost. All of them now lead to ONE restart,
    /// 250 ms after the last event, then a check that the output really renders.
    private var settleWork: DispatchWorkItem?
    private var settleNeedsReset = false

    private func scheduleSettle(fullReset: Bool) {
        settleNeedsReset = settleNeedsReset || fullReset
        settleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let reset = self.settleNeedsReset
            self.settleNeedsReset = false
            self.settleWork = nil
            self.rewire(fullReset: reset)
            self.checkRendering(attempt: 1)
        }
        settleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    /// The output node's clock must move. If it does not (engine stopped, or started on a device
    /// that is not running yet), restart from scratch — at most twice.
    private func checkRendering(attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.settleWork == nil else { return }      // a newer switch takes over
            let t1 = self.engine.outputNode.lastRenderTime.flatMap { $0.isSampleTimeValid ? $0.sampleTime : nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.settleWork == nil else { return }
                let t2 = self.engine.outputNode.lastRenderTime.flatMap { $0.isSampleTimeValid ? $0.sampleTime : nil }
                let rendering = self.engine.isRunning && t1 != nil && t2 != nil && t2! > t1!
                if rendering { return }
                NSLog("AURack: output not rendering after a device change (attempt \(attempt)) — restarting")
                guard attempt < 3 else { return }
                self.rewire(fullReset: true)
                self.checkRendering(attempt: attempt + 1)
            }
        }
    }

    /// Most plugins come up allowed to render at most 512 frames per call: with a 1024-sample
    /// device buffer they refuse to render (kAudioUnitErr_TooManyFramesToProcess) → silence.
    /// Raised to 4096 (max buffer offered: 1024, plus margin for sample-rate conversion).
    private func ensureMaxFrames(_ au: AUAudioUnit) {
        let need: AUAudioFrameCount = 4096
        guard au.maximumFramesToRender < need else { return }
        let allocated = au.renderResourcesAllocated
        if allocated { au.deallocateRenderResources() }
        au.maximumFramesToRender = need
        if allocated { try? au.allocateRenderResources() }
    }

    /// Total latency of the effects chain, in frames: what "Instrument + FX" lags behind the
    /// instrument (every stage, bypassed or not, delays by its plugin's latency — see configureDelay).
    var fxChainLatencyFrames: Int {
        Int((effects.reduce(0) { $0 + min(2, $1.latency) } * sampleRate).rounded())
    }

    /// The DRUMS wait for the instrument's sound: delayed by the instrument's latency plus the
    /// effects chain's (a DSP emulation can lag tens of ms — the drums would come out ahead of it).
    private func updateDrumsLatency() {
        let inst = min(0.5, instrument?.latency ?? 0)
        drums.latencyFrames = (inst * sampleRate).rounded() + Double(fxChainLatencyFrames)
    }

    /// Pure delay on the dry path = plugin latency (no feedback, no filtering).
    private func configureDelay(_ e: Slot) {
        e.dryDelay.delayTime = min(2, e.latency)
        e.dryDelay.feedback = 0
        e.dryDelay.wetDryMix = 100
        e.dryDelay.lowPassCutoff = Float(sampleRate / 2)
    }

    /// MIX knob (0…1): only the wet/dry gains move — instant, glitch-free.
    func setMix(_ value: Float, at index: Int) {
        guard effects.indices.contains(index) else { return }
        effects[index].mix = min(max(value, 0), 1)
        effects[index].applyMix()     // (bypassed: stays dry-only until IN is switched back on)
    }

    /// Times every render of the output unit (pre → post) for the DSP load display.
    private func installLoadMeter() {
        loadMeter.sampleRate = sampleRate
        guard !loadMeterInstalled, let au = engine.outputNode.audioUnit else { return }
        let cb: AURenderCallback = { refCon, flags, _, bus, frames, _ in
            guard bus == 0 else { return noErr }
            let m = Unmanaged<LoadMeter>.fromOpaque(refCon).takeUnretainedValue()
            if flags.pointee.contains(.unitRenderAction_PreRender) { m.pre() }
            else if flags.pointee.contains(.unitRenderAction_PostRender) { m.post(frames: frames) }
            return noErr
        }
        if AudioUnitAddRenderNotify(au, cb, Unmanaged.passUnretained(loadMeter).toOpaque()) == noErr {
            loadMeterInstalled = true
        }
    }

    /// CAPTURE taps: the output unit drives the timeline (cycle start / end), the instrument tap
    /// and the make-up gain give "Instrument" and "Instrument + FX". Installed once: these nodes stay.
    private func installCaptureTaps() {
        guard !captureTapsInstalled, let out = engine.outputNode.audioUnit else { return }
        let inst = instTapNode.audioUnit, fx = makeupNode.audioUnit
        let ref = Unmanaged.passUnretained(capture).toOpaque()
        let outCB: AURenderCallback = { refCon, flags, _, bus, frames, _ in
            guard bus == 0 else { return noErr }
            let c = Unmanaged<CaptureRecorder>.fromOpaque(refCon).takeUnretainedValue()
            if flags.pointee.contains(.unitRenderAction_PreRender) { c.cycleBegin() }
            else if flags.pointee.contains(.unitRenderAction_PostRender) { c.cycleEnd(frames: Int(frames)) }
            return noErr
        }
        let instCB: AURenderCallback = { refCon, flags, _, bus, frames, io in
            guard bus == 0, flags.pointee.contains(.unitRenderAction_PostRender) else { return noErr }
            let c = Unmanaged<CaptureRecorder>.fromOpaque(refCon).takeUnretainedValue()
            c.writeInstrument(io, frames: Int(frames), silent: flags.pointee.contains(.unitRenderAction_OutputIsSilence))
            return noErr
        }
        let fxCB: AURenderCallback = { refCon, flags, _, bus, frames, io in
            guard bus == 0, flags.pointee.contains(.unitRenderAction_PostRender) else { return noErr }
            let c = Unmanaged<CaptureRecorder>.fromOpaque(refCon).takeUnretainedValue()
            c.writeFX(io, frames: Int(frames), silent: flags.pointee.contains(.unitRenderAction_OutputIsSilence))
            return noErr
        }
        let ok = AudioUnitAddRenderNotify(out, outCB, ref) == noErr
        let ok2 = AudioUnitAddRenderNotify(inst, instCB, ref) == noErr
        let ok3 = AudioUnitAddRenderNotify(fx, fxCB, ref) == noErr
        if !(ok && ok2 && ok3) { NSLog("AURack: capture taps not all installed (out \(ok), inst \(ok2), fx \(ok3))") }
        captureTapsInstalled = ok
    }

    private func installMeterTap() {
        let mixer = engine.mainMixerNode
        mixer.removeTap(onBus: 0)
        mixer.installTap(onBus: 0, bufferSize: 512, format: nil) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            var l: Float = 0
            var r: Float = 0
            for i in 0..<n { l = max(l, abs(data[0][i])) }
            if channels > 1 { for i in 0..<n { r = max(r, abs(data[1][i])) } } else { r = l }
            self.meterLock.lock()
            self.peakL = max(self.peakL, l)
            self.peakR = max(self.peakR, r)
            self.meterLock.unlock()
        }
    }

    /// L/R peaks since the previous call (0…1+), then reset.
    func readPeaks() -> (Float, Float) {
        meterLock.lock()
        let v = (peakL, peakR)
        peakL = 0
        peakR = 0
        meterLock.unlock()
        return v
    }

    func activeNotes() -> [Bool] {
        midiLock.lock()
        var n = notesOn
        midiLock.unlock()
        if arp.isOn {
            let a = arp.soundingNotes
            for i in 0..<128 where a[i] { n[i] = true }
        }
        return n
    }

    /// True if MIDI arrived less than `window` seconds ago.
    func midiRecentlyActive(within window: TimeInterval = 0.12) -> Bool {
        midiLock.lock()
        let t = lastMIDITime
        midiLock.unlock()
        return Date.timeIntervalSinceReferenceDate - t < window
    }

    func load(_ desc: AudioComponentDescription, name: String,
              completion: @escaping (Result<AVAudioUnit, Error>) -> Void) {
        AVAudioUnit.instantiate(with: desc, options: []) { unit, error in
            DispatchQueue.main.async {
                if let unit { completion(.success(unit)) }
                else { completion(.failure(error ?? RackError.instantiate(name))) }
            }
        }
    }

    /// Plugins taken out of the rack are released 2 s later, not on the spot. Some plugins (Arturia
    /// Piano V2, seen crashing) still have their editor view alive in an autorelease pool when the unit
    /// goes: disposing the unit first makes the view's teardown call into freed plugin code.
    private var retired: [AVAudioUnit] = []
    private func retire(_ unit: AVAudioUnit) {
        retired.append(unit)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.retired.removeAll { $0 === unit }
        }
    }

    func setInstrument(_ unit: AVAudioUnit?) throws {
        if let unit { try checkStereo(unit, needsInput: false) }
        // Changing the instrument keeps what the ARP holds (latched chord, held keys): the arpeggio
        // carries on on the new instrument, on the same grid as the drums. Removing it clears the ARP.
        allNotesOff(keepArp: unit != nil)
        engine.stop()
        if let old = instrument { engine.detach(old.unit); retire(old.unit) }
        instrument = unit.map { Slot(unit: $0) }
        if let unit { engine.attach(unit) }
        rewire()
    }

    @discardableResult
    func addEffect(_ unit: AVAudioUnit, bypassed: Bool = false, mix: Float = 1, at index: Int? = nil) throws -> Slot {
        try checkStereo(unit, needsInput: true)
        engine.stop()
        engine.attach(unit)
        let slot = Slot(unit: unit)
        slot.bypassed = bypassed
        slot.mix = mix
        if let index, index >= 0, index <= effects.count { effects.insert(slot, at: index) } else { effects.append(slot) }
        rewire()
        return slot
    }

    func removeEffect(at index: Int) {
        guard effects.indices.contains(index) else { return }
        engine.stop()
        engine.detach(effects[index].unit); retire(effects[index].unit)
        effects.remove(at: index)
        rewire()
    }

    func moveEffect(from: Int, to: Int) {
        guard effects.indices.contains(from), to >= 0, to < effects.count, from != to else { return }
        let s = effects.remove(at: from)
        effects.insert(s, at: to)
        rewire()
    }

    func setBypass(_ on: Bool, at index: Int) {
        guard effects.indices.contains(index) else { return }
        guard effects[index].bypassed != on else { return }
        effects[index].bypassed = on
        effects[index].rampMix()      // instant, no graph rebuild (used to restart the engine)
        onChange?()
    }

    func clearAll() {
        allNotesOff()
        engine.stop()
        if let i = instrument { engine.detach(i.unit); retire(i.unit) }
        for e in effects { engine.detach(e.unit); retire(e.unit) }
        instrument = nil
        effects = []
        makeupDB = 0
        rewire()
    }

    private func checkStereo(_ unit: AVAudioUnit, needsInput: Bool) throws {
        let fmt = stereoFormat
        let au = unit.auAudioUnit
        do {
            if needsInput {
                guard au.inputBusses.count > 0 else { throw RackError.format(unit.name) }
                try au.inputBusses[0].setFormat(fmt)
            }
            guard au.outputBusses.count > 0 else { throw RackError.format(unit.name) }
            try au.outputBusses[0].setFormat(fmt)
        } catch let e as RackError {
            throw e
        } catch {
            throw RackError.format(unit.name)
        }
    }

    // MARK: Components

    static func components(_ types: [OSType]) -> [AVAudioUnitComponent] {
        let mgr = AVAudioUnitComponentManager.shared()
        return types.flatMap { t in
            mgr.components(matching: AudioComponentDescription(componentType: t, componentSubType: 0,
                                                               componentManufacturer: 0, componentFlags: 0,
                                                               componentFlagsMask: 0))
        }.sorted {
            ($0.manufacturerName.lowercased(), $0.name.lowercased()) <
            ($1.manufacturerName.lowercased(), $1.name.lowercased())
        }
    }

    // MARK: MIDI

    private func refreshMIDITarget() {
        midiLock.lock()
        midiBlock = instrument?.unit.auAudioUnit.scheduleMIDIEventBlock
        midiInstrument = instrument?.unit as? AVAudioUnitMIDIInstrument
        midiLock.unlock()
        installArpObserver()
    }

    /// The arpeggiator runs in the instrument's pre-render callback: its notes are placed
    /// at exact sample offsets inside the buffer about to be rendered.
    private func installArpObserver() {
        if let au = arpObservedAU, let t = arpObserverToken { au.removeRenderObserver(t) }
        arpObserverToken = nil
        arpObservedAU = nil
        guard let au = instrument?.unit.auAudioUnit, let block = au.scheduleMIDIEventBlock else { return }
        let arp = self.arp
        let sr = sampleRate
        let clock = hostClock
        let cap = capture
        arpObserverToken = au.token(byAddingRenderObserver: { flags, ts, frames, bus in
            guard flags.contains(.unitRenderAction_PreRender), bus == 0 else { return }
            // musical position of this cycle on the ARP / DRUMS bar grid → plugins' own sync
            if let g = arp.gridForDrums(start: ts.pointee.mSampleTime, frames: Int(frames), hostTime: ts.pointee.mHostTime, sampleRate: sr) {
                let beat = (ts.pointee.mSampleTime - g.origin) / (sr * 60 / g.bpm)
                clock.update(bpm: g.bpm, beat: beat, sampleRate: sr)
                cap.gridAt(beat: beat, bpm: g.bpm)
            }
            arp.render(sampleTime: ts.pointee.mSampleTime, hostTime: ts.pointee.mHostTime,
                       frames: Int(frames), sampleRate: sr) { st, d1, d2, offset in
                cap.arpEvent(st, d1, d2, offset: offset)
                var bytes = (st, d1, d2)
                withUnsafePointer(to: &bytes) { p in
                    block(AUEventSampleTimeImmediate + AUEventSampleTime(offset), 0, 3,
                          UnsafeRawPointer(p).assumingMemoryBound(to: UInt8.self))
                }
            }
        })
        arpObservedAU = au
    }

    /// Space bar brings the groove back by hand: no more waiting for a note (AUTOSTART).
    func disarmGroove() { arp.disarmGroove() }

    /// Groove brought back by Space: with AUTOSTART, it waits for the next chord (beat 1).
    @discardableResult
    func resumeGroove() -> Bool { arp.resumeGroove() }

    /// Drum module settings from the UI.
    func setDrums(_ settings: DrumMachine.Settings) {
        drums.settings = settings
        arp.setDrumsAudible(settings.enabled && settings.muted != true)
        // switched on mid-song (a plugin's own arpeggiator in latch playing): no wait for a note
        let sounding = settings.enabled && !arp.isGridLocked && capture.isSounding()
        arp.setGridLocked(settings.enabled, sounding: sounding)
    }

    /// Arpeggiator settings from the UI. Switching it on silences notes already sent directly.
    func setArp(_ settings: Arpeggiator.Settings) {
        let wasOn = arp.isOn
        if settings.enabled && !wasOn {
            for ch: UInt8 in 0..<16 { deliverMIDI(0xB0 | ch, 123, 0) }
        }
        arp.settings = settings
    }

    /// MIDI input (hardware or computer keyboard): notes go to the arpeggiator when it is on.
    /// `played: false`: sent by AU Rack itself (all notes off…), not recorded as played.
    func sendMIDI(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, length: Int = 3, played: Bool = true) {
        if played && status & 0xF0 == 0x90 && d2 > 0 {
            midiLock.lock()
            let wake = instrumentSilenced
            instrumentSilenced = false
            midiLock.unlock()
            if wake { instTapNode.globalGain = 0 }                       // PANIC over: sound back
        }
        if played {
            // MIDI LED: everything you play — notes, pedal, wheels, aftertouch, program changes — and
            // nothing AU Rack sends on its own (controllers resent after a change, All Notes Off…)
            midiLock.lock(); lastMIDITime = Date.timeIntervalSinceReferenceDate; midiLock.unlock()
            capture.recordPlayed(status, d1, d2, length: length)
            arp.played(status, d1, d2, hostTime: mach_absolute_time())     // AUTOSTART: maybe beat 1
        }
        if arp.noteIn(status, d1, d2) { return }
        deliverMIDI(status, d1, d2, length: length)
    }

    private let sendLock = NSLock()

    /// Sends straight to the instrument.
    private func deliverMIDI(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, length: Int = 3) {
        midiLock.lock()
        let block = midiBlock
        let inst = midiInstrument
        let kind = status & 0xF0
        let note = Int(d1 & 0x7F)
        if kind == 0x90 && d2 > 0 { notesOn[note] = true; channelsUsed |= 1 << UInt16(status & 0x0F) }
        else if kind == 0x80 || (kind == 0x90 && d2 == 0) { notesOn[note] = false }
        else if kind == 0xB0 && (d1 == 123 || d1 == 120) { notesOn = [Bool](repeating: false, count: 128) }
        midiLock.unlock()
        capture.recordDirect(status, d1, d2, length: length)
        // MIDI input, computer keyboard and AU Rack itself can send at the same instant from three
        // threads: one at a time, never two calls into the plugin's event queue together.
        sendLock.lock()
        defer { sendLock.unlock() }
        if let block {
            var bytes = (status, d1, d2)
            withUnsafeBytes(of: &bytes) { p in
                block(AudioRack.immediate, 0, length, p.bindMemory(to: UInt8.self).baseAddress!)
            }
        } else if let inst {
            if length == 2 { inst.sendMIDIEvent(status, data1: d1) }
            else { inst.sendMIDIEvent(status, data1: d1, data2: d2) }
        }
    }

    /// `keepArp`: silence the instrument but keep what the arpeggiator holds (latched chord, held
    /// keys) — used on an output switch, so a latched arpeggio carries on on the new device.
    /// Channels a note was ever played on (PANIC sends them a note-off for every note).
    private var channelsUsed: UInt16 = 1

    /// PANIC (Esc, or File / menu-bar menu): every sound stops — a note left hanging by a plugin,
    /// the ARP's latched chord. Sustain released, All Sound Off and All Notes Off on the 16 channels,
    /// and a note-off for each of the 128 notes on every channel used (for the plugins that ignore
    /// All Notes Off). Then the instrument and every effect are reset: a voice stuck inside the
    /// plugin, a delay's repeats, a reverb tail — all cleared (their settings untouched). DRUMS, tempo
    /// and settings untouched.
    func panic() {
        arp.reset()                                    // latch emptied, its notes released next cycle
        midiLock.lock(); let used = channelsUsed; midiLock.unlock()
        for ch: UInt8 in 0..<16 {
            deliverMIDI(0xB0 | ch, 64, 0)
            deliverMIDI(0xB0 | ch, 120, 0)
            deliverMIDI(0xB0 | ch, 123, 0)
            guard used & (1 << UInt16(ch)) != 0 else { continue }
            for n: UInt8 in 0..<128 { deliverMIDI(0x80 | ch, n, 0) }
        }
        instrument?.unit.reset()
        for e in effects { e.unit.reset() }
        // A plugin's own arpeggiator in latch keeps playing from its memory, out of any host's reach:
        // the instrument's output stays silent until the next note played (which, with a latch,
        // replaces the old chord anyway).
        midiLock.lock(); instrumentSilenced = true; midiLock.unlock()
        instTapNode.globalGain = -96
    }
    /// After PANIC: the instrument silent until a note is played (MIDI input or computer keyboard).
    private var instrumentSilenced = false

    func allNotesOff(keepArp: Bool = false) {
        if !keepArp { arp.reset() }
        for ch: UInt8 in 0..<16 {
            sendMIDI(0xB0 | ch, 123, 0, played: false)   // All Notes Off
            // Sustain off — except on an output switch (keepArp): a pedal still held must stay held.
            if !keepArp { sendMIDI(0xB0 | ch, 64, 0, played: false) }
        }
    }

    private func setupMIDI() {
        MIDIClientCreateWithBlock("AU Rack" as CFString, &midiClient) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.connectMIDISources() }
            }
        }
        MIDIInputPortCreateWithProtocol(midiClient, "AU Rack In" as CFString, ._1_0, &midiPort) { [weak self] list, _ in
            self?.handleMIDI(list)
        }
        connectMIDISources()
    }

    private static func displayName(_ obj: MIDIObjectRef) -> String {
        var cf: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(obj, kMIDIPropertyDisplayName, &cf) == noErr,
              let s = cf?.takeRetainedValue() else { return "Source \(obj)" }
        return s as String
    }

    func connectMIDISources() {
        for src in connectedSources { MIDIPortDisconnectSource(midiPort, src) }
        connectedSources.removeAll()
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            guard src != 0, !disabledSourceNames.contains(AudioRack.displayName(src)) else { continue }
            if MIDIPortConnectSource(midiPort, src, nil) == noErr { connectedSources.append(src) }
        }
        onChange?()
    }

    /// All sources present (enabled or not).
    var midiSourceNames: [String] {
        (0..<MIDIGetNumberOfSources()).map { AudioRack.displayName(MIDIGetSource($0)) }
    }

    var enabledMIDISourceNames: [String] {
        midiSourceNames.filter { !disabledSourceNames.contains($0) }
    }

    func setMIDISource(_ name: String, enabled: Bool) {
        if enabled { disabledSourceNames.remove(name) } else { disabledSourceNames.insert(name) }
        UserDefaults.standard.set(Array(disabledSourceNames), forKey: "midi.disabledSources")
        allNotesOff()
        connectMIDISources()
    }

    var midiChannel: Int {
        get { midiLock.lock(); defer { midiLock.unlock() }; return channelFilter }
        set {
            midiLock.lock(); channelFilter = max(0, min(16, newValue)); midiLock.unlock()
            UserDefaults.standard.set(channelFilter, forKey: "midi.channel")
            allNotesOff()
            onChange?()
        }
    }

    private func handleMIDI(_ list: UnsafePointer<MIDIEventList>) {
        let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words) ?? 12
        var activity = false
        midiLock.lock()
        let filter = channelFilter
        midiLock.unlock()
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            let words = UnsafeRawPointer(packet).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self)
            var i = 0
            while i < count {
                let w = words[i]
                let mt = Int(w >> 28)
                let size: Int
                switch mt {
                case 0, 1, 2, 6, 7: size = 1
                case 3, 4, 8, 9, 10: size = 2
                case 11, 12: size = 3
                default: size = 4
                }
                // MIDI clock (system real-time) is ignored: ARP / DRUMS always run on their own tempo.
                if mt == 2 { // MIDI 1.0 channel voice
                    let status = UInt8((w >> 16) & 0xFF)
                    let d1 = UInt8((w >> 8) & 0x7F)
                    let d2 = UInt8(w & 0x7F)
                    let kind = status & 0xF0
                    if filter == 0 || Int(status & 0x0F) == filter - 1 {
                        if kind == 0xB0 || kind == 0xE0 {
                            midiLock.lock(); recordController(status, d1, d2); midiLock.unlock()
                        }
                        sendMIDI(status, d1, d2, length: (kind == 0xC0 || kind == 0xD0) ? 2 : 3)
                        activity = true
                    }
                }
                i += size
            }
        }
        if activity, let cb = onMIDIActivity { DispatchQueue.main.async(execute: cb) }
    }

    // MARK: Audio devices

    static func defaultOutputDevice() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    static func outputDevices() -> [OutputDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            guard outputChannels(id) > 0 else { return nil }
            let n = deviceName(id) ?? LF("Device %u", id)
            guard !isHiddenAggregate(n) else { return nil }   // CoreAudio's internal proxy, not a real device
            return OutputDevice(id: id, name: n)
        }
    }

    static func deviceName(_ id: AudioDeviceID) -> String? {
        var na = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                            mScope: kAudioObjectPropertyScopeGlobal,
                                            mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var ns = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let st = withUnsafeMutablePointer(to: &name) { AudioObjectGetPropertyData(id, &na, 0, nil, &ns, $0) }
        return st == noErr ? name?.takeRetainedValue() as String? : nil
    }

    static func outputChannels(_ id: AudioDeviceID) -> Int {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                           mScope: kAudioDevicePropertyScopeOutput,
                                           mElement: kAudioObjectPropertyElementMain)
        var s: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr, s > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(s), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// "CADefaultDeviceAggregate-<pid>-<n>": private aggregate macOS creates so the engine
    /// can follow the system default output. Never shown to the user.
    static func isHiddenAggregate(_ name: String) -> Bool {
        name.hasPrefix("CADefaultDeviceAggregate")
    }

    /// The real device the sound goes to (resolves CoreAudio's private aggregate).
    static func realOutputDevice(_ id: AudioDeviceID) -> AudioDeviceID {
        guard let n = deviceName(id), isHiddenAggregate(n) else { return id }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioAggregateDevicePropertyActiveSubDeviceList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 {
            var subs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
            if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &subs) == noErr,
               let out = subs.first(where: { outputChannels($0) > 0 }) {
                return out
            }
        }
        return defaultOutputDevice()
    }

    /// Device the sound actually goes to, and its name, for display.
    var outputDevice: AudioDeviceID { AudioRack.realOutputDevice(currentDevice) }
    var outputDeviceName: String {
        let n = AudioRack.deviceName(outputDevice) ?? ""
        return n.isEmpty || AudioRack.isHiddenAggregate(n) ? L("Default output") : n
    }

    func setOutputDevice(_ id: AudioDeviceID) {
        allNotesOff(keepArp: true)
        engine.stop()
        guard let au = engine.outputNode.audioUnit else { return }
        var dev = id
        let st = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                      &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        if st == noErr { currentDevice = id }
        keepRackRate()
        applySavedBufferSize()
        scheduleSettle(fullReset: false)     // one clean restart once the device has settled
    }

    /// Keep the rack's sample rate when the output changes (as a DAW keeps its project rate):
    /// if the new device runs at another rate but can run at the rack's, it is set to the rack's.
    /// Otherwise every plugin would have to be prepared again at the new rate — seconds of silence
    /// with heavy synths (wavetables reloaded) and a held sustain pedal lost in the reset.
    private func keepRackRate() {
        guard renderRate > 0 else { return }
        let dev = AudioRack.realOutputDevice(currentDevice)
        let now = AudioRack.nominalSampleRate(dev)
        guard now > 0, now != renderRate, AudioRack.supports(dev, rate: renderRate) else { return }
        var r = Float64(renderRate)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &r)
        NSLog("AURack: output device rate \(now) → \(renderRate) Hz (keep the rack's rate): \(st == noErr ? "ok" : "refused \(st)")")
    }

    static func supports(_ dev: AudioDeviceID, rate: Double) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &ranges) == noErr else { return false }
        return ranges.contains { rate >= $0.mMinimum - 0.5 && rate <= $0.mMaximum + 0.5 }
    }

    /// Output chosen in AU Rack's menu: AU Rack always plays on the Mac's output, so the choice
    /// becomes the Mac's default output and the system-output listener below moves the engine there
    /// (the path that works with AVAudioEngine; setting the output unit's device directly while the
    /// engine sits on CoreAudio's default-device aggregate was ignored). Falls back to the direct
    /// switch if macOS refuses the change.
    func chooseOutputDevice(_ id: AudioDeviceID) {
        guard id != AudioRack.defaultOutputDevice() else {
            if id != outputDevice { setOutputDevice(id) }
            return
        }
        var dev = id
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                            UInt32(MemoryLayout<AudioDeviceID>.size), &dev)
        if st != noErr { setOutputDevice(id) }          // listener does the switch on success
        AudioRack.preferredOutputUID = AudioRack.choiceUID(id)
    }

    // MARK: Preferred output (the interface you play on)

    /// The output last chosen on purpose (AU Rack's menu, or System Settings while the previous
    /// output was still there). At launch, and whenever it is plugged back in, AU Rack goes back to
    /// it — the audio interface rather than the Mac's speakers.
    static var preferredOutputUID: String? {
        get { UserDefaults.standard.string(forKey: "output.preferredUID") }
        set { UserDefaults.standard.set(newValue, forKey: "output.preferredUID") }
    }

    /// UID of a device the user can pick (nil for CoreAudio's private aggregate).
    static func choiceUID(_ id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let st = withUnsafeMutablePointer(to: &uid) { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0) }
        guard st == noErr, let s = uid?.takeRetainedValue() as String?, !s.isEmpty,
              !isHiddenAggregate(deviceName(id) ?? "") else { return nil }
        return s
    }

    /// Back to the preferred output if it is connected and not already playing.
    func restorePreferredOutput() {
        guard let uid = AudioRack.preferredOutputUID,
              let dev = AudioRack.outputDevices().first(where: { AudioRack.choiceUID($0.id) == uid })?.id,
              dev != outputDevice else { return }
        NSLog("AURack: back to the preferred output \(AudioRack.deviceName(dev) ?? uid)")
        chooseOutputDevice(dev)
    }

    private var lastDeviceListChange = Date.distantPast

    /// Devices plugged in / out: the preferred interface, back, is taken again.
    private func watchDeviceList() {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            self?.lastDeviceListChange = Date()
            // let macOS settle its own default first
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.restorePreferredOutput() }
        }
    }

    /// AU Rack plays on the Mac's output: set explicitly at launch (the engine could otherwise keep
    /// a stale device), then followed whenever the system output changes (System Settings, menu bar).
    private func followSystemOutput() {
        let def = AudioRack.defaultOutputDevice()
        if let au = engine.outputNode.audioUnit {
            var id = def
            if AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr { currentDevice = def }
        }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            guard let self else { return }
            let now = AudioRack.defaultOutputDevice()
            guard now != self.currentDevice else { return }
            // changed by hand while the previous output is still connected: that is the new preference
            // (a device unplugged is not a choice)
            // a switch macOS makes itself when something is plugged in (AirPods, HDMI…) is not a choice
            let before = AudioRack.realOutputDevice(self.currentDevice)
            if Date().timeIntervalSince(self.lastDeviceListChange) > 3,
               AudioRack.outputDevices().contains(where: { $0.id == before }),
               let uid = AudioRack.choiceUID(now) { AudioRack.preferredOutputUID = uid }
            self.setOutputDevice(now)
        }
    }

    func bufferSize() -> UInt32 {
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(currentDevice, &addr, 0, nil, &size, &frames)
        return frames
    }

    /// Buffer size chosen for each output device (by UID), re-applied at launch / device change.
    private var bufferKey: String {
        let real = AudioRack.realOutputDevice(currentDevice)
        return AudioRack.deviceUID(real) ?? AudioRack.deviceName(real) ?? "default"
    }

    func applySavedBufferSize() {
        let saved = UserDefaults.standard.dictionary(forKey: "bufferSizes") as? [String: Int] ?? [:]
        guard let f = saved[bufferKey], f > 0, UInt32(f) != bufferSize() else { return }
        writeBufferSize(UInt32(f))
    }

    static func deviceUID(_ id: AudioDeviceID) -> String? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                           mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let st = withUnsafeMutablePointer(to: &uid) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) }
        return st == noErr ? uid?.takeRetainedValue() as String? : nil
    }

    private func writeBufferSize(_ frames: UInt32) {
        var f = frames
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(currentDevice, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &f)
    }

    func setBufferSize(_ frames: UInt32) {
        var saved = UserDefaults.standard.dictionary(forKey: "bufferSizes") as? [String: Int] ?? [:]
        saved[bufferKey] = Int(frames)
        UserDefaults.standard.set(saved, forKey: "bufferSizes")
        var f = frames
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(currentDevice, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &f)
        rewire()        // restart the engine so every unit renders at the new size
    }

    // MARK: Sessions

    func saved(_ s: Slot) -> SavedUnit {
        var data: Data?
        if let st = s.unit.auAudioUnit.fullStateForDocument {
            data = try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0)
        }
        let d = s.component
        return SavedUnit(type: d.componentType, subType: d.componentSubType, manufacturer: d.componentManufacturer,
                         name: s.name, state: data, bypassed: s.bypassed, mix: s.mix)
    }

    func snapshot() -> RackSession {
        RackSession(instrument: instrument.map(saved), effects: effects.map(saved),
                    volume: pendingVolume ?? engine.mainMixerNode.outputVolume, arp: arp.settings, drums: drums.settings,
                    makeup: makeupDB, buffer: bufferSize())
    }

    func applyState(_ su: SavedUnit, to unit: AVAudioUnit) {
        guard let data = su.state,
              let st = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return }
        unit.auAudioUnit.fullStateForDocument = st
    }

    /// Reloads a session. `completion` receives the names of plugins that could not be restored.
    /// Opens a session. The new plugins are loaded and set up first, while the current session keeps
    /// playing and stays on screen; then everything is swapped in one go (one engine restart instead
    /// of one per plugin) — no "no instrument" step in between, and much faster with long chains.
    func restore(_ session: RackSession, completion: @escaping ([String]) -> Void) {
        let all: [SavedUnit] = (session.instrument.map { [$0] } ?? []) + session.effects
        var loaded = [AVAudioUnit?](repeating: nil, count: all.count)
        var failed: [String] = []
        let group = DispatchGroup()
        for (i, su) in all.enumerated() {
            group.enter()
            load(su.description, name: su.name) { result in
                if case .success(let u) = result { loaded[i] = u } else { failed.append(su.name) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            // settings into the plugins before they go live
            for (i, u) in loaded.enumerated() { if let u { self.applyState(all[i], to: u) } }

            // swap, silent: output muted, one stop / rewire / start
            self.pendingVolume = session.volume
            self.engine.mainMixerNode.outputVolume = 0
            self.allNotesOff()
            self.engine.stop()
            if let b = session.buffer, b > 0, b != self.bufferSize() { self.writeBufferSize(b) }
            if let i = self.instrument { self.engine.detach(i.unit); self.retire(i.unit) }
            for e in self.effects { self.engine.detach(e.unit); self.retire(e.unit) }
            self.instrument = nil
            self.effects = []

            var start = 0
            if session.instrument != nil {
                start = 1
                if let u = loaded[0] {
                    if (try? self.checkStereo(u, needsInput: false)) != nil {
                        self.engine.attach(u)
                        self.instrument = Slot(unit: u)
                    } else { failed.append(all[0].name) }
                }
            }
            for k in start..<all.count {
                guard let u = loaded[k] else { continue }
                if (try? self.checkStereo(u, needsInput: true)) != nil {
                    self.engine.attach(u)
                    let slot = Slot(unit: u)
                    slot.bypassed = all[k].bypassed
                    slot.mix = all[k].mix ?? 1
                    self.effects.append(slot)
                } else { failed.append(all[k].name) }
            }
            self.makeupDB = session.makeup ?? 0
            var arpSettings = session.arp ?? Arpeggiator.Settings()
            arpSettings.migrate()
            self.setArp(arpSettings)
            var drumSettings = session.drums ?? DrumMachine.Settings()
            drumSettings.migrate()
            self.setDrums(drumSettings)
            // DRUMS on in the session: they wait for the first note played, even if they were already
            // on before the load (AUTOSTART)
            if drumSettings.enabled && drumSettings.muted != true { self.arp.armIfQuiet() }
            self.rewire()
            completion(failed)
            self.fadeIn(to: session.volume)
        }
    }

    /// Master volume being restored (the knob shows it while the output fades in).
    private(set) var pendingVolume: Float?

    /// Output back up after a session load: 60 ms of settling, then a ~100 ms fade.
    private var fadeID = 0      // a new session load cancels the fade still running from the previous one

    private func fadeIn(to volume: Float) {
        fadeID += 1
        let id = fadeID
        let mixer = engine.mainMixerNode
        mixer.outputVolume = 0
        let steps = 12
        for k in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + 0.008 * Double(k)) {
                guard self.fadeID == id else { return }
                mixer.outputVolume = volume * Float(k) / Float(steps)
                if k == steps { self.pendingVolume = nil }
            }
        }
    }
}
