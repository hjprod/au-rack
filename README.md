# AU Rack

**A standalone Audio Unit host for macOS: one instrument, an unlimited effects chain, an arpeggiator / trance gate and a drum machine — played live from a MIDI or computer keyboard, without a DAW.**

![AU Rack in its three themes: Modern, Studio and Retro](docs/themes.png)

**[⬇ Download the latest version (DMG)](https://github.com/hjprod/au-rack/releases/latest/download/AU-Rack.dmg)** · universal (Apple Silicon + Intel) · free and open source (MIT) · user manuals in English and French attached to [each release](https://github.com/hjprod/au-rack/releases/latest)

> **First launch:** AU Rack is not notarized by Apple, so macOS blocks it the first time. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

*[Version française plus bas](#français)* · Questions and ideas: [Discussions](https://github.com/hjprod/au-rack/discussions) · Bugs: [Issues](https://github.com/hjprod/au-rack/issues)

Load a software synth (AUv2 or AUv3), stack as many AU effects behind it as you like, and play it from any MIDI controller. Close the window and AU Rack moves to the menu bar: the synth keeps playing like a hardware module.

<p align="center"><img src="docs/rack.png" width="560" alt="The full rack: instrument, ARP in CHORD mode, DRUMS, three effects"></p>

**Trance gate on any synth.** The ARP's CHORD mode retriggers the held chord on 16-step accented patterns, locked to the built-in drums and to the plugins' own tempo:

![ARP module in CHORD mode, pattern 3-3-2, latched](docs/arp.png)

**Find plugins by what they are, not only by name** — category, emulated hardware, maker initials:

<p align="center"><img src="docs/picker.png" width="480" alt="Plugin picker: searching virus finds Virus TI by name and OsTIrus as an emulation"></p>

## Features

- **1 instrument + unlimited effects.** Drag to reorder the effects, and use per-effect **IN** switches for a host-side bypass that works with every plugin.
- **Arpeggiator / trance gate.** ARP button on the instrument: UP, DOWN, U/D, RND, ORD, HARP (orchestral harp arpeggios) and CHORD modes, 10 accented trance gate patterns, rate, octaves, gate, swing, latch; own tempo (120 BPM on first launch, then the last tempo you set; incoming MIDI clock is ignored).
- **Drums.** A small built-in kick / hat / clap groove (4 patterns) on the arpeggiator's tempo, to play trance gates against.
- **Capture.** AU Rack always keeps the last 2 minutes. Press ⌘K (or ⌃⌥⌘K from any app) when an idea comes: instrument, effects, drums and MIDI become aligned WAV and MIDI files, cut to the bar and tagged with their tempo, ready to drop in any DAW.
- **Autostart.** When nothing plays, your first note is beat 1: arpeggio, drums, the plugins' own arpeggiators and sequencers, and the capture all start on it.
- **Make-up advice.** A small LED on the MAKE-UP knob shows the gain that brings the instrument to −18 LUFS, a console's line level; ⌥-click to apply.
- **Panic.** Esc stops every note, even a plugin's own latched arpeggio.
- **MIX knob per effect.** 100 % = series; lower values run the effect in parallel with the dry signal (parallel compression, saturation…), with automatic latency compensation.
- **Plugin windows.** Plugins open in their own UI (AUv3, then AUv2 Cocoa, then the generic Apple view), at their own size. AU Rack never stretches a plugin (a source of missed clicks); a plugin that offers several sizes resizes itself and the window follows.
- **Fast plugin picker.** It has a search field with instant filtering, arrow-key navigation and Return to load.
- **Emulation search.** Find plugins by the gear they emulate ("virus" → OsTIrus, "303" → Phoscyon).
- **Semantic search.** Type `phaser`, `reverb`, `tape` or `vocal` to find every matching plugin, even when its name says nothing. It relies on:
  - 52 categories with French and English synonyms;
  - a database of about 380 known plugins;
  - the AU tags each plugin declares;
  - heuristics on plugin names.
- **AI categories.** *Plugin → Export Plugin List…* writes your plugin list. An AI assistant can categorize it, and *Import AI Categories…* brings the result back. The format is `{ "Maker | Name": ["phaser", "modulation"] }`.
- **MIDI.** Choose which sources to use and set a channel filter (omni or 1–16). The computer keyboard also plays notes, mapped by physical key position so it works on AZERTY and QWERTY.
- **Audio settings.** Pick the output device and the buffer size, and watch the master meters.
- **Sessions.** Save and reload `.aurack` files, which keep each plugin's state, the order of the chain and the bypass settings.
- **Three themes.**
  - **Modern** (⌘1): espresso, copper and orange.
  - **Studio** (⌘2): bead-blasted metal front in the spirit of the Neve Portico II, red, white and slate cylindrical knobs with a heavy, damped feel.
  - **Retro** (⌘3): satin black front in the spirit of the Lexicon PCM 81, blue dot-matrix VFD displays, flat fluted knobs.
- **Menu bar mode.** Closing the window hides the app from the Dock while the audio keeps running. The menu bar icon lets you:
  - show the rack again;
  - open the instrument or an effect;
  - mute;
  - quit.
- **Bilingual.** The interface is in English or French, following the macOS language.

## Requirements

- macOS 11 Big Sur or later, on Apple Silicon and Intel (universal binary).
- To build: Xcode (it ships the Swift back-deployment library the Intel slice needs below macOS 12.3). With the Command Line Tools alone (`xcode-select --install`), the build still works but the Intel slice then needs macOS 12.3.

## Build & install

```sh
bash build.sh            # builds "AU Rack.app" in the current folder
bash build.sh install    # builds and copies it to /Applications
open "/Applications/AU Rack.app"
bash test.sh             # 130 logic and stress tests, no audio needed
```

Every push is built (universal) and tested by GitHub Actions.

### Disk image

```sh
bash dist.sh             # builds build/AU-Rack.dmg (installs dmgbuild via pip on first run)
```

### First launch

AU Rack is signed ad hoc, not notarized by Apple, so macOS blocks it the first time when it was downloaded:
open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
Or, in Terminal: `xattr -dr com.apple.quarantine "/Applications/AU Rack.app"`

## Limitations

- There is one instrument per rack and a single chain: no sends, buses or split routing (per-effect MIX covers parallel processing).
- Plugins built into a DAW (Logic Pro's, Ableton Live's, Bitwig's…) only exist inside that DAW, so AU Rack cannot load them. It loads the Audio Units installed on the Mac.
- Every effect runs in stereo.
- MIDI: notes, controllers, pitch bend, program change and aftertouch reach the instrument; SysEx does not (patch dumps and SysEx-based editors will not work through AU Rack). Incoming MIDI clock is ignored: AU Rack runs on its own tempo.

---

## Français

**[⬇ Télécharger la dernière version (DMG)](https://github.com/hjprod/au-rack/releases/latest/download/AU-Rack.dmg)** · universel (Apple Silicon + Intel) · gratuit et open source (MIT) · manuels en français et en anglais joints à [chaque release](https://github.com/hjprod/au-rack/releases/latest)

> **Premier lancement :** AU Rack n'est pas notarisé par Apple, macOS le bloque la première fois. Ouvrez **Réglages Système → Confidentialité et sécurité**, descendez et cliquez sur **Ouvrir quand même**.

Questions et idées : [Discussions](https://github.com/hjprod/au-rack/discussions) · Bugs : [Issues](https://github.com/hjprod/au-rack/issues)

**Hôte Audio Unit autonome pour macOS : un slot instrument et une chaîne d'effets illimitée, dans une fenêtre façon rack hardware.**

AU Rack charge un synthé logiciel (AUv2 ou AUv3), y ajoute autant d'effets AU que vous voulez et se joue depuis n'importe quel clavier MIDI, sans DAW. Quand vous fermez la fenêtre, l'app passe dans la barre des menus et le synthé continue de jouer comme un module hardware.

### Fonctions

- **Arpégiateur / trance gate.** Bouton ARP sur l'instrument : modes UP, DOWN, U/D, RND, ORD, HARP (arpèges de harpe façon orchestre) et CHORD, 10 patterns de trance gate accentués, vitesse, octaves, gate, swing, latch ; tempo propre (120 BPM au premier lancement, puis le dernier tempo réglé ; l'horloge MIDI entrante est ignorée).
- **Batterie.** Un petit rythme intégré kick / charley / clap (4 patterns) au tempo de l'arpégiateur, pour jouer les trance gates sur un kick.
- **Capture.** AU Rack garde toujours les 2 dernières minutes. ⌘K (ou ⌃⌥⌘K depuis n'importe quelle app) quand une idée vient : instrument, effets, batterie et MIDI deviennent des fichiers WAV et MIDI alignés, calés sur la mesure et marqués de leur tempo, prêts à glisser dans n'importe quel DAW.
- **Autostart.** Quand rien ne joue, votre première note est le temps 1 : arpège, batterie, arpégiateurs et séquenceurs des plugins, et capture partent dessus.
- **Conseil de make-up.** Une petite LED sur le potard MAKE-UP indique le gain qui amène l'instrument à −18 LUFS, le niveau ligne d'une console ; ⌥-clic pour l'appliquer.
- **Panique.** Échap coupe toutes les notes, même l'arpège en latch d'un plugin.
- **Recherche par émulation.** « virus » trouve OsTIrus, « 303 » trouve Phoscyon.
- **Bouton MIX par effet.** À 100 % l'effet est en série ; en dessous, il passe en parallèle avec le son direct (compression parallèle, saturation…), avec compensation automatique de la latence.
- **Un instrument et des effets en nombre illimité.** Les effets se réordonnent par glisser-déposer. Le bypass **IN** se fait côté hôte, donc il est fiable avec tous les plugins.
- **Fenêtres plugin.** L'interface native de chaque plugin s'affiche à sa propre taille. AU Rack n'étire jamais un plugin (source de clics décalés) ; un plugin qui propose plusieurs tailles se redimensionne lui-même et la fenêtre suit.
- **Recherche sémantique.** En tapant `phaser`, `reverb` ou `tape`, vous trouvez tous les plugins concernés, même si leur nom ne le dit pas. Vous pouvez exporter votre liste de plugins, la faire catégoriser par une IA, puis réimporter le résultat.
- **MIDI.** Vous choisissez les sources et le canal (omni ou 1 à 16). Le clavier de l'ordinateur joue aussi des notes, en AZERTY comme en QWERTY.
- **Sessions.** Les fichiers `.aurack` conservent l'état des plugins, l'ordre de la chaîne et les bypass.
- **Trois thèmes.** Moderne (⌘1), Studio (⌘2) et Rétro (⌘3).
- **Barre des menus.** L'icône donne accès au rack, à l'instrument, aux effets, à la coupure du son et à la commande Quitter.
- **Bilingue.** L'interface s'affiche en français ou en anglais selon la langue de macOS.

### Compilation

```sh
bash build.sh install && open "/Applications/AU Rack.app"
```

`bash test.sh` lance les 130 tests de logique et de charge, sans audio. Chaque envoi sur GitHub est compilé et testé automatiquement.

AU Rack tourne sous macOS 11 ou plus récent. Les messages SysEx ne sont pas transmis à l'instrument (envois de patchs, éditeurs SysEx). Pour compiler, installez Xcode ; avec les seuls Command Line Tools (`xcode-select --install`), la version Intel demande macOS 12.3.

`bash dist.sh` (installe `dmgbuild` via pip au premier lancement) produit une image disque `build/AU-Rack.dmg` : il suffit de glisser AU Rack dans Applications.

Au premier lancement d'une version téléchargée, macOS bloque l'app (signée ad hoc, non notarisée) : **Réglages Système → Confidentialité et sécurité → Ouvrir quand même**, ou `xattr -dr com.apple.quarantine "/Applications/AU Rack.app"`.

## License

MIT
