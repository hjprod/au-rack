# Changelog

## 1.3.2 — 2026-12-20
- **Space starts the groove again on your next chord.** With AUTOSTART on, the second press of Space no longer brings the groove back in the middle of a bar that kept running in silence: the latched chord is let go, and the next chord you play is beat 1 for the arpeggio and the DRUMS. The bottom display says so. Keys still held when you press Space play at once on the running grid; with AUTOSTART off, everything comes back at once as before, latched chord included.

## 1.3.1 — 2026-12-16
HARP, played like a harpist in an orchestra.

### Changed
- **HARP plays like a harpist in an orchestra.**
  - **The cycle fills the bar.** A cycle (bass string, up to the top, back down) fills 1, 2 or 4 bars — the nearest to what RATE and OCT give — and starts on a downbeat, its strings evenly spread across it. RATE sets the pace; the chord sets how many strings share the bar.
  - **Chord changes as a harpist's hand.** A chord played while the arpeggio sweeps comes in on the next beat, where the hand is, carrying on in the same direction on the new chord's strings without breaking the even spread. The old chord's strings that are not in the new one are damped (étouffé), and so are its bass strings below C4 (the left hand damps the bass on a change of harmony); the treble notes common to both chords ring on.
  - **Chords gathered.** A chord's keys never land together: the first string waits 40 ms after a starting chord's first key (it is always the chord's bass, whatever key came first), and a new chord comes in on the first beat at least 80 ms after its last key — never on a stray key.
  - **Touch.** The keys' velocity only colours the level (127 → 94, 40 → 68), with a gentle swell towards the top; the string nearest each beat is a little stronger (+8 %, +12 % on the downbeat). Two hands of four fingers: the left hand below C4, the right hand from it; each string but the bass a hair late (0–4 ms) and a hair softer or louder (±5 %), a hand taking over 3 ms later, a hand moving on after four strings 2 ms later. The bass string falls exactly on the downbeat.
  - **Strings ring as on a harp**: longer in the bass, shorter in the treble (×2 at C2, ×½ at C6).
  - **A concert harp's range**, C1 to G7: a chord below is taken up an octave, strings above G7 are left out. OCT goes from 2 to 4.
  - **RING.** In HARP the GATE knob reads RING (how long the strings ring) and turns smoothly; SWING stays at 0, dimmed. RING is kept apart from the other modes' GATE: leaving HARP brings back the GATE and SWING you had, coming back brings back the RING you left.
- MODE: the long click stops at UP and CHORD instead of going round; double-click (back to UP) leaves HARP properly.
- 142 tests.

## 1.3.0 — 2026-12-13
Two new features, CAPTURE and AUTOSTART, and a long list of fixes to the timing between the drums, the arpeggiator and the plugins.

### New
- **CAPTURE: AU Rack always keeps the last 2 minutes.** Nothing to arm, nothing lights up. When an idea comes, press ⌘K (or ⌃⌥⌘K from any app, or right-click the message display in the bottom bar ▸ Capture): the last 2 minutes become files in a folder of their own in `~/Music/AU Rack/Captures` (date · instrument · tempo), all on the same sample-exact window — drop them in any DAW and they line up. « Show Last Capture in Finder » (⇧⌘K) opens that folder with the files selected, ready to drag.
  - **Instrument only**: the synth's raw output, before the effects, without the DRUMS.
  - **Instrument + effects**: after the effects chain and the make-up gain, without the DRUMS — the chain's latency compensated, so it lines up with the other stems.
  - **DRUMS**: the drums alone.
  - **Main output**: instrument + effects + DRUMS, before MASTER and the limiter. Not written when the drums did not play: it would be the same file as Instrument + effects.
  - **MIDI (after the ARP)**: what the instrument received — arpeggiator notes, CC, pitch bend. Not written when the ARP did not play.
  - **MIDI (played, before the ARP)**: what you played on the keyboard.
  - **The last phrase only**: after a pause of more than 3 beats (instrument silent, no note played — the DRUMS do not count), the capture starts at the first note after it.
  - ⌃⌥⌘K works while AU Rack runs in the background (rack window closed too). No Accessibility permission needed.
  - Confirmation: a line in the message display, and the menu-bar icon turns into a check mark for 4 s. No sound, no flash.
  - ⌘K while a reverb or delay tail still rings: the capture waits for it to fade (at most 15 s) so the tail is whole. Playing again meanwhile ends the wait; ⌘K again captures at once.
  - Silence cut at both ends, to the sample, the same points for every track. Option « Files Aligned to the Bar » (on by default): whole bars on the ARP / DRUMS grid, from beat 1 to beat 1 — drop the files at bar 1 in your DAW at the same tempo, ready to loop.
  - Effects latency: what the plugins report is compensated, and what they do not report is measured on the signal (up to 50 ms). The DRUMS stem is lined up with the instrument's latency too.
  - The WAVs carry their tempo (acid chunk). The MIDI files carry the whole tempo map, notes where they were played. Audio: 32-bit float WAV at the rack's rate (never clips). MIDI: type 0, 960 PPQ. Silent tracks are not written. Up to 131 072 MIDI events per stream.
  - Right-click the message display for the CAPTURE menu: Capture, and the tracks to keep (the menu stays open while you tick them).
- **AUTOSTART: your first note is beat 1.** When nothing plays (no arpeggio, DRUMS off or muted, no key down for 2 bars), the next note or chord restarts the bar grid exactly where you play it: the arpeggio's first step, the first kick, the plugins' own sync (arpeggiators, sequencers, synced delays) and CAPTURE's bar 1 all start together.
  - The sustain pedal counts as playing: held, the grid goes on; the 2 bars of silence count from when it is let go.
  - DRUMS switched on while nothing plays wait, silent, for that first note. Switched on while something plays (a plugin's own arpeggiator in latch…), they join the running grid at once.
  - CHORD mode: keys arriving up to 40 ms after a step join it — the first chord plays whole.
  - On by default; untick « Autostart » in the tempo menu (click a BPM display) to let the grid just run.
- **MAKE-UP advice.** A small LED on the MAKE-UP knob's scale, in each theme's style, shows the make-up that brings the instrument and its effects to −18 LUFS (EBU R128 loudness over the last minute of playing, pauses left out, measured before the make-up, DRUMS not counted) — perceived loudness, a working level close to line level (a stereo sine at −18 dBFS measures −18 LUFS; on real sounds the RMS level in dBFS differs by 1 to 4 dB with the timbre) — so every synth comes out equally loud. Lit while the knob is away from it, dimmed once it is there; ⌥-click the knob to apply it; the tooltip gives the measured loudness. Beyond the knob's −12…+24 dB, it stays lit at the end stop and the tooltip gives the real need, to make up with the instrument's own volume.
- **PANIC: Esc stops every note.** In the rack window or any plugin's window (the plugin still gets the key), or from the File and menu-bar menus: sustain released, All Sound Off and All Notes Off on the 16 channels, a note-off for every note on the channels played, the ARP's latched chord emptied, the instrument and every effect reset (stuck voices, delay repeats, reverb tails — settings untouched). The instrument then stays silent until you play a note: even a plugin's own arpeggiator in latch, which no host can stop, goes quiet. DRUMS, tempo and settings untouched.

### Changed
- **DRUMS in time with the instrument.** They join the bar grid the plugins already follow instead of starting a new one (a plugin arpeggiator — an emulated Virus for instance — stayed out of phase), and they are played late by the instrument's and effects' latency, so they come out with the instrument's sound instead of ahead of it (DSP emulations can lag tens of ms).
- **Plugin windows show each plugin at its own size: AU Rack no longer zooms them.** Stretched from outside, many plugins (Arturia, Surge, some Waves…) missed clicks or stopped refreshing parts of their display. Like in Logic, a plugin that offers several sizes resizes itself and the window follows, centred again vertically when it grows (Arturia's effects drawer…). The Plugin menu's zoom items are gone.
- **Closing a plugin's window hides it, as in Logic.** Its interface is created once and kept while the plugin is in the rack. Built and torn down at every opening, some interfaces (Soundtoys EchoBoy…) ended up no longer following their own controls.
- **Sessions bring the DRUMS back as saved** (no longer reopened muted): with AUTOSTART they wait for your first note.
- **The audio interface you play on is remembered.** The output last chosen on purpose is taken again at launch and whenever it is plugged back in, instead of the Mac's speakers.
- The AU Rack window always opens centred on screen, a little larger than before; it is centred again when it grows or shrinks (effect added or removed, ARP or DRUMS shown) or a session is opened.
- Open, Save and folder dialogs are free windows instead of sheets covering the rack.
- The MIDI LED shows everything you play — sustain pedal, wheels, aftertouch and program changes included — and no longer blinks for what AU Rack sends on its own.
- Studio and Retro themes: every instrument or effect gets its own screws, turned at random.

### Fixed
- **Engine restarts no longer break the groove.** Adding or removing an effect, or switching the output, restarts the audio engine and its clock. The bar grid now carries on: the DRUMS keep playing in time (they could fall silent), the ARP keeps its steps, and the plugins' own arpeggiators and sequencers no longer freeze.
- Off 120 BPM (132, 126…), the DRUMS could skip a step every few bars (a step falling right at a buffer boundary).
- Effects loaded with no instrument were not rendered; some (Soundtoys) then ignored their own controls.
- Every plugin is told the transport started (only the first one was), and told again when AUTOSTART makes your first note beat 1.
- Keys let go, the ARP's last notes finish their gate at the right sample; a note-off sent ahead could cut the same note played again right after.
- With 4 096-sample buffers at fast rates (1/32 at 300 BPM), the ARP could play a step just before beat 1 after an AUTOSTART.
- Notes from the MIDI input, the computer keyboard and AU Rack itself reach the instrument one at a time, never two calls into the plugin together.

### Under the hood
- 130 tests (`bash test.sh`), stress tests included: random playing and settings, engine restarts, three threads at once, ring overflows, hundreds of random MIDI files and captures read back, loudness measurement, every interface string translated.
- Code clean-up: unused paths, helpers and 22 interface strings no longer shown removed.
- `dist.sh` names the disk image `AU-Rack.dmg`, so the download link `releases/latest/download/AU-Rack.dmg` always points to the latest version.

## 1.2.4 — 2026-12-10
Under the hood only: no change in the interface or the sound.
- **DRUMS never drop a buffer any more.** When the display happened to read the arpeggiator or drum settings at the exact moment the drums rendered, the drums played a silent buffer (a rare gap in the kick). They now carry on with the last known tempo grid and settings.
- **No memory allocation on the audio thread in the arpeggiator.** The note sequence (UP, DOWN, HARP…) is built when you play or change a setting, not at every step; note-offs are handled in place. Safer at small buffer sizes.
- **Host clock for the plugins** (tempo and position sent to synced delays and synth sequencers): lock fixed, and it never makes a plugin's render wait.
- Effect bypass clicked twice quickly, or two sessions loaded in a row: the newer volume ramp cancels the older one instead of interleaving with it.
- Leftover MIDI-clock sync code removed from the arpeggiator (incoming MIDI clock has been ignored since 1.2).
- Logic tests (`bash test.sh`) for the arpeggio sequences, HARP, the HARP settings switch, old settings and step timing; GitHub Actions builds and tests every push. `build.sh` cleans its temporary files even when a step fails.
- Documented: SysEx is not passed to the instrument.

## 1.2.3 — 2026-12-06
- **macOS 11 Big Sur supported**, on Intel and Apple Silicon (1.2.2 needed macOS 12, or 12.3 on Intel). Nothing in AU Rack needed macOS 12: the limit came from the build tools. `build.sh` now targets macOS 11.0 (`MIN_MACOS` to change it); built with Xcode, the Intel slice gets Apple's Swift back-deployment library. With the Command Line Tools alone, the Intel slice stays at macOS 12.3, with a warning.
- **New ARP mode HARP**: orchestral harp arpeggios. The held chord is spread as a harpist writes it — open fifth in the bass, then the chord tones in close position up OCT octaves — and played up and back down, strings ringing under each other (GATE sets how long: 8 steps at 100 %), velocity swelling on the way up. Choosing HARP sets RATE 1/16T, OCT 4 and LATCH on; leaving it brings back the RATE, OCT and LATCH you had before.
- New Session starts the DRUMS on 4/4 (kick only) instead of 4/4+HAT.
- The master tempo is remembered from one launch to the next (120 BPM on first launch); sessions keep their own.
- **Fixed (Retro theme): the lowest HEADROOM LED (24) stayed lit in silence.** It now lights only when the signal reaches −24 dBFS.

## 1.2.2 — 2026-12-05
- **Fixed: switching the audio output while playing could leave the new device silent and drop a held sustain pedal** (e.g. MacBook speakers → MOTU M4 with a latched arpeggio and the pedal down). A switch fires several system events in a row; AU Rack restarted on each one while the device was still coming up. It now waits for the switch to settle (250 ms) and does one clean restart, checks that the output clock is really running (and restarts again if not), and no longer sends "sustain off" on an output switch. Held pedals and wheels are sent again 150 ms, 600 ms and 1.5 s after the restart.
- **Fixed: changing the instrument stopped a latched arpeggio** while the drums kept playing. The latched chord (and a held sustain pedal) now carries over to the new instrument, on the same grid. Removing the instrument clears the ARP and now also mutes the DRUMS (IN off, pattern kept); ⌘Z brings back the instrument and the drums together.
- **Fixed: crash when changing the instrument** (seen with Arturia Piano V2, on the second change). The plugin was released while its editor view was still alive; the view is now taken out of the window when the editor closes, and plugins leaving the rack are released 2 s later.
- `build.sh`: if the Intel slice no longer compiles (Apple is removing Intel support from its tools), the build carries on for Apple Silicon only, with a warning. `ARCHS_STRICT=1` makes it stop instead.
- **The rack keeps its sample rate when the output changes**, as a DAW keeps its project rate: if the new device runs at another rate (e.g. M4 at 48 kHz, MacBook speakers at 44.1 kHz) but supports the rack's, it is switched to the rack's rate. Plugins no longer have to be prepared again — no more seconds of silence with heavy synths, and the sound state (held pedal included) carries over.

## 1.2.1 — 2026-12-05
- **Universal binary**: AU Rack now runs natively on Intel Macs as well as Apple Silicon (1.2.0 was built for Apple Silicon only). `build.sh` compiles both slices and joins them with `lipo`; `ARCHS="arm64" ./build.sh` builds a single slice. The Intel slice needs macOS 12.3 or later.

## 1.2.0 — 2026-12-05
- **Arpeggiator / trance gate.** ARP button on the instrument: the ARP module unfolds under it.
  - Modes UP, DOWN, U/D, RND, ORD and **CHORD** (the held chord retriggered on a gate pattern).
  - CHORD mode: 10 accented 16-step trance gate patterns (GATE1, GATE2, PUMP, OFF8, GALOP, 3-3-2, STUT, STUT2, SYNC, BUILD): each step has its own velocity (PUMP = soft hit on the beat, swelling after it). Live step display, bar height = velocity.
  - Every display opens a drop-down list on click (wheel / drag still work); the whole arpeggiator is also in the menu-bar icon's menu.
  - Rate 1/4 to 1/32 with triplets (CHORD mode: 1/8, 1/16, 1/32 only, so the gate stays locked to the kick), 1–4 octaves, swing, latch; GATE clicks on 25 / 50 / 75 / 90 / 100 % of the step and shows its note value and the gap before the next step (90 % = a short breath before the next hat / clap).
  - Own tempo, 120 BPM by default, set by hand (drag, wheel, menu). Incoming MIDI clock is ignored on purpose: a hardware clock (e.g. a groovebox) made the timing unstable.
  - Sample-accurate (notes placed inside the audio buffer); saved in sessions; on/off also in the menu bar. ARP and DRUMS LEDs stay lit while on.
- Search ignores dashes and spaces ("jup8" → JUP-8 V, "tb303" → TB-303) and knows the Arturia V Collection and Roland model codes ("JP" → JUP-8 V, TAL-J-8, JE-8086…).
- **Drums.** DRUMS button on the instrument: a small synthesized groove (909-style kick with tune / decay, off-beat open hat, clap) with 4 patterns (4/4, 4/4+HAT, 4/4+CLAP, FULL) and a level knob. Same tempo and bar grid as the arpeggiator, so trance gates sit on the kick (and stay on it when the tempo changes); goes straight to the master; also in the menu-bar menu.
- **Space bar** works the IN switches of ARP and DRUMS (bypass / mute) — it mutes what is playing and the next press brings back only that (one module or both): the groove keeps running in time underneath and comes back exactly on the grid, latched chord included. Also in the menu-bar menu.
- Full drum settings (pattern, tune, decay, level, tempo) in the menu-bar menu. Default kick decay: shortest (0.15 s). Kick tune shown as a note ("55.0 Hz (A1)"), 40–75 Hz, with note presets E1–D2; the TUNE knob clicks on semitones.
- GATE and TUNE detents can be bypassed: hold ⇧ while dragging (or scrolling) for any value in between (e.g. 63 % gate, a kick tuned a few cents sharp). A normal drag then holds the value until it reaches the next detent.
- **IN switch on the ARP and DRUMS modules** (right-hand end, same switch as the effects): mutes without folding the module away. DRUMS: silent, the groove keeps running in time (5 ms fade, no click). ARP: bypass, the notes go straight to the instrument; the arpeggio keeps counting on the grid and the latched chord comes back in time. Also in the menus.
- **The window scales the whole rack** (19" proportions kept): drag any edge to make it smaller or larger; the green button gives the largest rack that fits the screen. The height **follows the rack** (grows / shrinks when effects, ARP or DRUMS are added or removed, up to the screen height; beyond that it scrolls).
- Effects are moved by dragging their left edge only (grip dots and slot number; the rack ear on hardware themes), with a hand cursor there: no accidental moves when reaching for a control.
- Studio / Retro: ARP and DRUMS share a column grid on the right — GATE over TUNE, SWING over DECAY, LATCH over LEVEL, same spacing — and the section titles are no longer hidden.
- DRUMS: kick DECAY is now a **length locked to the tempo**, with detents on note values (1/32, 1/16, 1/16., 1/8, 1/8., 1/4, 1/4., 1/2; ⇧ for anything in between): the kick ends before the next hit at any tempo, as when setting a kick in the mix. Default 1/8 (0.25 s at 120 BPM).
- DRUMS: the kick's tail now really ends (smooth fade between 2× and 3× the decay) instead of ringing at −30 dB into the next kick; meters fall back between kicks (linear 60 dB/s fall); the three meters share the same −24 dB … 0 dBFS scale.
- DRUMS: one button per groove (4/4, +HAT, +CLAP, FULL), the selected one lit; clicking the lit one mutes the drums (all buttons go dark), clicking any one brings them back in on that groove; the drop-down on the display is gone (the display still shows the groove and the playhead; the menus keep a Pattern submenu).
- Bottom screen: text shrinks to fit instead of being cut with "…"; shorter keyboard hint and messages.
- **Master tempo** screen at the right end of the bottom bar (BPM, always visible): drag / wheel 1 BPM, ⇧ 0.1, click for presets — drives ARP, DRUMS and the plugins. The ARP and DRUMS modules no longer have their own BPM screen.
- **Host tempo for the plugins**: AU Rack now gives its plugins tempo, 4/4, beat position and a running transport, like a DAW — synths with their own arpeggiator / sequencer (OsTIrus…) and tempo-synced delays follow AU Rack's BPM and the ARP / DRUMS bar grid.
- **Make-up gain** at the end of the chain (MAKE-UP knob, −12 … +24 dB in 1 dB steps, ⇧ for fine adjustment, on the last rack plate, saved with the session) for plugin chains that come out low, and a **0 dBFS output limiter** (Apple peak limiter, after master volume and drums) with a LIMIT light.
- **Undo / Redo** (⌘Z / ⇧⌘Z, Edit menu): add / remove / move an effect (a removed effect comes back with its settings), IN, MIX, instrument change or removal, master volume, ARP and DRUMS settings. A knob turn is one undo step. Plugin parameters are undone in the plugin's own editor.
- **Recent sessions**: right-click the Dock icon to reopen a recent session in one click, even when AU Rack is not running (as in Logic; uses the macOS recent documents list); also in File ▸ Open Recent and the menu-bar menu.
- The window opens directly at its final size (no quick resize at launch).
- **Session library**: one folder of sessions (default Documents/Templates AURack). OPEN… and SAVE… open the macOS panels right in it (no new folders, no tags); File ▸ Sessions (menu bar) lists every session (click to load) and manages them: rename, duplicate, delete (to the Trash), show in Finder, change folder.
- Launching AU Rack from a session (Dock right-click, Finder, recent): the window appears directly with that session, no default rack first.
- Switching sessions: the new plugins load while the current session keeps playing, then everything is swapped at once (single engine restart) — no empty "no instrument" step, much faster with long chains.
- No more blip when opening a session: output silent while the plugins load, then a short fade-in; DRUMS opened muted start silent.
- Sessions keep their buffer size (restored when the session is opened).
- Sessions keep each effect's IN / bypass state.
- AU Rack plays on the Mac's output device: set at launch and followed live when the system output changes.
- **Fixed: choosing an output in AU Rack's audio menu did nothing while playing.** The choice now becomes the Mac's output (AU Rack always plays there) and the rack moves to it on the fly, with that device's saved buffer size.
- **Fixed: no sound after switching to an output at another sample rate** (e.g. MOTU M4 at 48 kHz → MacBook speakers at 44.1 kHz). The plugins are now prepared again at the new rate, and the engine retries once from scratch if it fails to start. A latched arpeggio keeps playing through the switch (it used to stop until a key was played).
- **Default session = factory ARP and DRUMS.** Launching AU Rack without a session, or New Session, puts the arpeggiator (mode UP, 1/16, 1 octave, gate 50 %, no swing, no latch) and the drums (4/4 + HAT, kick 55 Hz, decay 1/8, level 70 %) back to their factory settings, both off; only the master tempo is kept. Saved sessions keep their own settings.
- **Fixed: a held sustain pedal was lost when the buffer size or the output changed while playing.** AU Rack remembers where the pedals and wheels are (sustain, sostenuto, soft, mod wheel, expression, pitch bend… every controller that holds a position) and sends them to the instrument again after the engine restarts.
- Opening a session saved with DRUMS brings the module back muted, ready to drop in (never playing on its own).
- Mutes are never recalled: at launch ARP / DRUMS come back unmuted (their settings are kept, as before); opening a session restores each effect IN / bypass as saved, ARP unmuted.
- Effect colours: delays now have their own colour (teal) instead of the reverb blue (EchoBoy was shown as "SPACE"). **Right-click an effect → Colour** to pick any colour for that plugin (remembered for every session), or back to Automatic.
- The MIX display stays lit at 100 % (SERIES) instead of dimming.
- The buffer size is remembered **for each output device** and re-applied at launch and when switching device (e.g. 128 on headphones, 256 at the studio).
- Dynamics (compressors, limiters…) are now indigo: orange is kept for the instrument, ARP and DRUMS, and is no longer offered for effects.
- Retro theme: Lexicon PCM 80/81-style semi-matte black faceplate (very fine, even texture, low sheen) with a discreet nod to the Lexicon blue band (faint tint, lower half of the header, from the display to the last control); Studio keeps its Portico II-style bead-blasted finish.
- Retro theme: PCM 81-style HEADROOM meter (5 rows of L | R LEDs: 0 dB red, 6 yellow, 12 / 18 / 24 green) and a Lexicon-red MIDI LED; no more diagonal glare line on the displays.
- Studio theme: Portico II-style knobs — smooth cylindrical caps with a flat matte top and a short white pointer, in a silkscreened ladder scale; bead-blasted metal caps — red (MASTER, MIX, GATE, LEVEL), white (TUNE) and dark slate (SWING, DECAY) — and a heavy, viscous rotation (twice the travel; the knob and the sound follow the hand with a ~75 ms damped lag).
- Retro theme: Lexicon hard-plastic knobs — flat black tops with rounded edges, a groove every 45° on the side, a white line from the centre, on white dot scales (MASTER included).
- Hardware themes lettered like the real panels: upright Helvetica on both (Portico II labels, PCM 81 keys), Lexicon's bold italic model line for the Retro header.
- Studio / Retro themes: rack screws at real M6 scale with a Phillips recess, each one turned at its own random angle, same black treated-steel head on an aluminium washer.
- Tempo by drag / wheel now moves in 1 BPM steps (whole numbers); ⇧ for 0.1 BPM steps.
- **Fixed: no sound with a 1024-sample buffer.** Plugins are now allowed to render up to 4096 frames per call (many default to 512 and went silent), and changing the buffer size restarts the audio engine cleanly.
- Discreet **DSP load** on the display ("DSP 23 %", ⚠︎ above 85 %).
- About panel shows the version without the build number.
- **Instant bypass**: the IN switch no longer rebuilds the audio graph (it used to restart the engine, with a short gap); it crossfades to the dry signal in ~30 ms, latency-compensated.
- The *Reset AI Categories* confirmation now defaults to Cancel.
- **Emulation search.** Plugins are found by the gear they emulate: "virus" finds OsTIrus / Osirus, "303" finds Phoscyon or ABL3, "1176" finds VC 76 / Comp FET-76… The picker lists them under EMULATIONS, and shows "≈ gear" next to each emulation.
- Imported AI categories are authoritative for the plugins they cover (automatic guesses are skipped for them).
- **Importing AI categories now merges** with what was imported before: new plugins are added, existing ones updated, the rest kept. New command *Plugin → Reset AI Categories…*.
- Makers can be searched by initials ("tus" → The Usual Suspects).
- The exported plugin list now contains a ready-to-paste prompt asking an AI for categories **and** "emulates: …" entries, so any maker can be covered.

## 1.1.0 — 2026-11-30
- **MIX knob on every effect** (host-side dry/wet). 100 % = series, as before; below 100 % the effect runs in parallel with the dry signal (parallel compression, saturation…).
- Automatic latency compensation of the dry path (follows the plugin's reported latency), so no comb filtering with lookahead / linear-phase / oversampled plugins.
- MIX is saved in sessions (older sessions open at 100 %).
- App Nap disabled: no throttling of the app or of the plugins' threads when AU Rack sits in the menu bar.
- Every plugin window (instrument and effects) opens centred on screen, including plugins that set their size after opening.
- The audio output menu no longer lists macOS's internal “CADefaultDeviceAggregate” device; the display shows the real output device.

## 1.0.1 — 2026-11-30 (not released separately)
- The audio output menu no longer lists macOS's internal “CADefaultDeviceAggregate” device; the display shows the real output device (speakers, audio interface…).

## 1.0.0 — 2026-11-29
First public release.

- Standalone Audio Unit host: 1 instrument + unlimited effects chain (AUv2 / AUv3).
- Host-side bypass, drag-and-drop reordering, sessions (`.aurack`).
- Plugin windows: native UI, resizable with locked aspect ratio, zoom remembered per plugin, kept on screen.
- Logic-style picker with semantic search (52 categories, FR/EN synonyms, ~380 known plugins, AI categories import/export).
- MIDI source selection and channel filter; computer keyboard as MIDI input.
- Three themes: Modern, Studio, Retro.
- Menu bar mode: closing the window keeps audio running; open the instrument (centred) or any effect from the menu bar.
- English / French interface (follows the macOS language).
- `dist.sh`: drag-to-Applications disk image.
