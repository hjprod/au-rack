import Foundation
import AVFoundation

/// “Semantic” search: categories + FR/EN synonyms, known-plugin database,
/// AU tags declared by plugins, name heuristics, and an imported AI category file.
struct PluginCategory {
    let id: String
    let label: String
    let parent: String?
    let synonyms: [String]
}

enum PluginCategories {

    // MARK: - Categories

    static let all: [PluginCategory] = [
        // Families
        .init(id: "modulation", label: "Modulation", parent: nil, synonyms: ["modulation", "mod", "modulateur"]),
        .init(id: "dynamics", label: "Dynamics", parent: nil, synonyms: ["dynamics", "dynamique", "dynamic"]),
        .init(id: "space", label: "Space", parent: nil, synonyms: ["space", "espace", "ambience", "ambiance"]),
        .init(id: "instrument", label: "Instrument", parent: nil, synonyms: ["instrument"]),

        // Modulation
        .init(id: "phaser", label: "Phaser", parent: "modulation", synonyms: ["phaser", "phase", "phasing", "dephaseur", "phase shifter"]),
        .init(id: "flanger", label: "Flanger", parent: "modulation", synonyms: ["flanger", "flange", "flanging", "jet"]),
        .init(id: "chorus", label: "Chorus", parent: "modulation", synonyms: ["chorus", "ensemble", "dimension", "doubler", "doubleur"]),
        .init(id: "tremolo", label: "Tremolo / Autopan", parent: "modulation", synonyms: ["tremolo", "trem", "autopan", "auto pan", "panner", "ducking", "volume shaper", "sidechain"]),
        .init(id: "vibrato", label: "Vibrato", parent: "modulation", synonyms: ["vibrato"]),
        .init(id: "rotary", label: "Rotary", parent: "modulation", synonyms: ["rotary", "leslie", "rotor", "cabine rotative"]),
        .init(id: "ringmod", label: "Ring mod / Freq shift", parent: "modulation", synonyms: ["ring mod", "ringmod", "ring modulator", "frequency shifter", "freq shift", "frequency shift"]),

        // Space
        .init(id: "reverb", label: "Reverb", parent: "space", synonyms: ["reverb", "reverbe", "reverberation", "verb", "hall", "room", "plate", "plaque", "spring", "ressort", "chamber", "shimmer", "convolution"]),
        .init(id: "delay", label: "Delay", parent: "space", synonyms: ["delay", "echo", "tape echo", "ping pong", "dub", "retard", "multitap"]),

        // EQ / filters
        .init(id: "eq", label: "EQ", parent: nil, synonyms: ["eq", "equalizer", "equaliser", "egaliseur", "egalisation", "parametric", "parametrique", "graphic eq", "tone", "tonalite", "pultec"]),
        .init(id: "filter", label: "Filter", parent: nil, synonyms: ["filter", "filtre", "lowpass", "low pass", "highpass", "high pass", "bandpass", "passe bas", "passe haut", "wah", "formant filter", "autofilter", "resonance"]),

        // Dynamics
        .init(id: "compressor", label: "Compressor", parent: "dynamics", synonyms: ["compressor", "compresseur", "compression", "comp", "bus comp", "glue", "1176", "la2a", "la-2a", "opto", "vca", "fet", "vari mu", "varimu", "fairchild"]),
        .init(id: "limiter", label: "Limiter", parent: "dynamics", synonyms: ["limiter", "limiteur", "maximizer", "maximiser", "maximiseur", "clipper", "loudness max", "brickwall"]),
        .init(id: "gate", label: "Gate / Expander", parent: "dynamics", synonyms: ["gate", "noise gate", "expander", "expandeur", "ducker"]),
        .init(id: "transient", label: "Transients", parent: "dynamics", synonyms: ["transient", "transitoire", "transients", "shaper", "punch", "attaque"]),
        .init(id: "deesser", label: "De-esser", parent: "dynamics", synonyms: ["de-esser", "deesser", "de esser", "sibilance", "sibilantes", "resonance suppressor"]),
        .init(id: "multiband", label: "Multiband", parent: "dynamics", synonyms: ["multiband", "multibande", "multi-band", "multi bande", "ott"]),

        // Color
        .init(id: "saturation", label: "Saturation / Distortion", parent: nil, synonyms: ["saturation", "saturateur", "saturator", "drive", "overdrive", "distortion", "distorsion", "disto", "fuzz", "tube", "lampe", "tape", "bande", "harmonic", "harmoniques", "exciter", "warmth", "chaleur", "crush", "bitcrusher", "bitcrush", "decimator", "waveshaper", "clip", "grit"]),
        .init(id: "ampsim", label: "Amp / Cab", parent: nil, synonyms: ["amp", "ampli", "amplifier", "amplificateur", "cabinet", "cab", "guitar amp", "bass amp", "pedalboard", "pedale", "stomp"]),
        .init(id: "lofi", label: "Lo-fi / Vintage", parent: nil, synonyms: ["lofi", "lo-fi", "lo fi", "vinyl", "vinyle", "cassette", "vhs", "tape stop", "wow", "flutter", "degrade", "retro", "vintage"]),

        // Pitch / voice
        .init(id: "pitch", label: "Pitch / Harmonizer", parent: nil, synonyms: ["pitch", "pitch shift", "pitch shifter", "harmonizer", "harmoniseur", "octaver", "octave", "transpose", "transposition", "autotune", "auto-tune", "tune", "correction", "whammy", "formant"]),
        .init(id: "vocoder", label: "Vocoder", parent: nil, synonyms: ["vocoder", "talkbox", "talk box"]),
        .init(id: "vocal", label: "Vocal", parent: nil, synonyms: ["vocal", "vocals", "voix", "voice", "chant", "choir", "chorale", "chorus vocal"]),

        // Stereo / space
        .init(id: "stereo", label: "Stereo / Imaging", parent: nil, synonyms: ["stereo", "imager", "image stereo", "width", "largeur", "wide", "widener", "elargisseur", "spread", "mid side", "midside", "m/s", "haas", "binaural", "spatial", "surround", "panning"]),

        // Creative
        .init(id: "granular", label: "Granular", parent: nil, synonyms: ["granular", "granulaire", "grain", "grains", "granulator"]),
        .init(id: "glitch", label: "Glitch / Stutter", parent: nil, synonyms: ["glitch", "stutter", "repeat", "beat repeat", "slicer", "gater", "trance gate", "buffer", "rythmique"]),
        .init(id: "creative", label: "Creative / Sound design", parent: nil, synonyms: ["creative", "creatif", "sound design", "morph", "morphing", "spectral", "freeze", "texture"]),
        .init(id: "multieffect", label: "Multi-effects", parent: nil, synonyms: ["multi-effect", "multi effect", "multieffet", "multi-effets", "multifx", "fx chain", "rack", "chaine"]),

        // Tools
        .init(id: "channelstrip", label: "Channel strip / Console", parent: nil, synonyms: ["channel strip", "channelstrip", "console", "tranche", "strip", "preamp", "preampli", "ssl", "neve", "api"]),
        .init(id: "mastering", label: "Mastering", parent: nil, synonyms: ["mastering", "master", "matrice mastering"]),
        .init(id: "analyzer", label: "Analysis / Metering", parent: nil, synonyms: ["analyzer", "analyser", "analyseur", "spectrum", "spectre", "meter", "metering", "vumetre", "vu", "loudness", "lufs", "oscilloscope", "scope", "correlation", "phase meter"]),
        .init(id: "restoration", label: "Restoration", parent: nil, synonyms: ["denoise", "de-noise", "debruiteur", "noise reduction", "reduction de bruit", "declick", "de-click", "dereverb", "restoration", "restauration", "repair", "hum"]),
        .init(id: "utility", label: "Utility", parent: nil, synonyms: ["utility", "utilitaire", "gain", "trim", "polarity", "polarite", "mono", "tuner", "accordeur", "routing"]),

        // Instruments
        .init(id: "synth", label: "Synth", parent: "instrument", synonyms: ["synth", "synthe", "synthesizer", "synthesiser", "synthetiseur", "subtractive", "soustractif", "additive", "lead", "poly", "mono synth"]),
        .init(id: "analog", label: "Analog synth", parent: "synth", synonyms: ["analog", "analogique", "vintage synth", "moog", "minimoog", "prophet", "jupiter", "juno", "oberheim", "polysix", "arp", "cs-80", "cs80"]),
        .init(id: "wavetable", label: "Wavetable", parent: "synth", synonyms: ["wavetable", "table d'onde", "tables d'onde"]),
        .init(id: "fm", label: "FM", parent: "synth", synonyms: ["fm", "dx7", "frequency modulation", "synthese fm"]),
        .init(id: "modular", label: "Modular", parent: "synth", synonyms: ["modular", "modulaire", "eurorack", "patch"]),
        .init(id: "sampler", label: "Sampler", parent: "instrument", synonyms: ["sampler", "echantillonneur", "sample", "samples", "rompler", "kontakt"]),
        .init(id: "piano", label: "Piano", parent: "instrument", synonyms: ["piano", "grand piano", "upright", "acoustic piano", "keys"]),
        .init(id: "epiano", label: "Electric piano", parent: "instrument", synonyms: ["rhodes", "wurlitzer", "wurli", "electric piano", "piano electrique", "epiano", "e-piano", "clavinet", "clav", "keys"]),
        .init(id: "organ", label: "Organ", parent: "instrument", synonyms: ["organ", "orgue", "hammond", "b3", "b-3", "farfisa", "combo organ"]),
        .init(id: "drums", label: "Drums / Drum machine", parent: "instrument", synonyms: ["drum", "drums", "batterie", "drum machine", "boite a rythmes", "808", "909", "beat", "beats", "percussion", "percussions", "kit"]),
        .init(id: "bass", label: "Bass", parent: "instrument", synonyms: ["bass", "basse", "sub", "sub bass", "303", "acid", "bassline"]),
        .init(id: "strings", label: "Strings / Orchestra", parent: "instrument", synonyms: ["strings", "cordes", "orchestra", "orchestre", "orchestral", "violin", "violon", "cello", "violoncelle"]),
        .init(id: "pad", label: "Pads / Textures", parent: "instrument", synonyms: ["pad", "pads", "ambient", "atmosphere", "nappe", "nappes", "drone"]),
        .init(id: "brass", label: "Brass / Winds", parent: "instrument", synonyms: ["brass", "cuivres", "horns", "trumpet", "trompette", "sax", "saxophone", "woodwind", "vents", "flute"]),
        .init(id: "guitar", label: "Guitar", parent: "instrument", synonyms: ["guitar", "guitare", "acoustic guitar", "guitare acoustique"]),
    ]

    private static let byID: [String: PluginCategory] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    private static let foldedSynonyms: [(id: String, syn: String)] =
        all.flatMap { c in c.synonyms.map { (c.id, fold($0)) } }

    static func label(_ id: String) -> String { L(byID[id]?.label ?? id) }

    // MARK: - Name heuristics ("=x" = exact word)

    private static let namePatterns: [(String, String)] = [
        ("phas", "phaser"), ("flang", "flanger"), ("chorus", "chorus"), ("ensemble", "chorus"), ("dimension", "chorus"),
        ("tremol", "tremolo"), ("autopan", "tremolo"), ("vibrat", "vibrato"), ("rotary", "rotary"), ("leslie", "rotary"),
        ("ringmod", "ringmod"), ("freqshift", "ringmod"), ("frequencyshift", "ringmod"),
        ("verb", "reverb"), ("hall", "reverb"), ("plate", "reverb"), ("shimmer", "reverb"), ("convol", "reverb"), ("=room", "reverb"),
        ("delay", "delay"), ("echo", "delay"), ("=dly", "delay"),
        ("=eq", "eq"), ("equaliz", "eq"), ("equalis", "eq"), ("pultec", "eq"),
        ("filter", "filter"), ("=wah", "filter"),
        ("compress", "compressor"), ("=comp", "compressor"), ("1176", "compressor"), ("la2a", "compressor"), ("=opto", "compressor"), ("=vca", "compressor"), ("=fet", "compressor"),
        ("limit", "limiter"), ("maximiz", "limiter"), ("maximis", "limiter"), ("clipper", "limiter"),
        ("gate", "gate"), ("expander", "gate"),
        ("transient", "transient"),
        ("esser", "deesser"),
        ("multiband", "multiband"),
        ("satur", "saturation"), ("drive", "saturation"), ("distort", "saturation"), ("fuzz", "saturation"), ("=tube", "saturation"),
        ("=tape", "saturation"), ("crush", "saturation"), ("decimat", "saturation"), ("waveshap", "saturation"), ("exciter", "saturation"), ("harmonic", "saturation"),
        ("amplif", "ampsim"), ("cabinet", "ampsim"), ("=amp", "ampsim"), ("=cab", "ampsim"), ("pedal", "ampsim"),
        ("lofi", "lofi"), ("vinyl", "lofi"), ("cassette", "lofi"), ("=vhs", "lofi"),
        ("pitch", "pitch"), ("harmoniz", "pitch"), ("octav", "pitch"), ("transpos", "pitch"), ("=tune", "pitch"), ("autotune", "pitch"),
        ("vocod", "vocoder"), ("talkbox", "vocoder"),
        ("vocal", "vocal"), ("choir", "vocal"), ("=voice", "vocal"), ("=voix", "vocal"),
        ("stereo", "stereo"), ("imager", "stereo"), ("widen", "stereo"), ("width", "stereo"), ("=wide", "stereo"), ("midside", "stereo"),
        ("granul", "granular"), ("=grain", "granular"),
        ("glitch", "glitch"), ("stutter", "glitch"), ("repeat", "glitch"), ("slicer", "glitch"),
        ("analy", "analyzer"), ("meter", "analyzer"), ("spectr", "analyzer"), ("scope", "analyzer"), ("loudness", "analyzer"), ("=lufs", "analyzer"),
        ("denois", "restoration"), ("declick", "restoration"), ("dereverb", "restoration"), ("restor", "restoration"),
        ("channelstrip", "channelstrip"), ("console", "channelstrip"), ("=strip", "channelstrip"), ("preamp", "channelstrip"),
        ("master", "mastering"),
        ("utility", "utility"), ("=gain", "utility"), ("=trim", "utility"), ("tuner", "utility"),
        ("synth", "synth"), ("sampl", "sampler"), ("piano", "piano"), ("rhodes", "epiano"), ("wurli", "epiano"),
        ("epiano", "epiano"), ("=ep", "epiano"), ("clav", "epiano"), ("organ", "organ"), ("orgue", "organ"), ("hammond", "organ"),
        ("drum", "drums"), ("808", "drums"), ("909", "drums"), ("percus", "drums"), ("=kit", "drums"),
        ("bass", "bass"), ("303", "bass"), ("string", "strings"), ("orchestr", "strings"), ("=pad", "pad"), ("=pads", "pad"),
        ("brass", "brass"), ("horn", "brass"), ("guitar", "guitar"), ("wavetable", "wavetable"), ("modular", "modular"),
    ]

    // MARK: - Known plugins (key = name compacted without spaces/dashes; < 4 chars = exact word)

    private static let known: [String: String] = [
        // Soundtoys
        "echoboy": "delay", "primaltap": "delay", "phasemistress": "phaser", "crystallizer": "delay,pitch,glitch",
        "decapitator": "saturation", "devilloc": "saturation,compressor", "radiator": "saturation,channelstrip",
        "filterfreak": "filter", "panman": "tremolo,stereo", "tremolator": "tremolo", "microshift": "stereo,chorus,pitch",
        "alterboy": "pitch,vocal", "littleplate": "reverb", "superplate": "reverb", "sieq": "eq", "effectrack": "multieffect",
        // Valhalla
        "vintageverb": "reverb", "valhallaroom": "reverb", "valhallaplate": "reverb", "valhallashimmer": "reverb",
        "supermassive": "reverb,delay", "valhalladelay": "delay", "freqecho": "delay,ringmod", "ubermod": "delay,modulation",
        "spacemodulator": "flanger,chorus",
        // FabFilter
        "proq": "eq", "proc": "compressor", "prol": "limiter", "promb": "multiband,compressor", "prods": "deesser",
        "prog": "gate", "pror": "reverb", "timeless": "delay", "saturn": "saturation,multiband", "volcano": "filter",
        "simplon": "filter", "twin2": "synth", "twin3": "synth",
        // Arturia
        "chorusjun6": "chorus", "chorusdimensiond": "chorus", "flangerbl20": "flanger", "phaserbitron": "phaser",
        "delaytape201": "delay", "delayeternity": "delay", "delaymemorybrigade": "delay", "revplate140": "reverb",
        "revspring636": "reverb", "revintensity": "reverb", "compfet76": "compressor", "compvca65": "compressor",
        "comptubesta": "compressor", "compdiode609": "compressor", "pre1973": "channelstrip", "pretrida": "channelstrip",
        "prev76": "channelstrip", "busforce": "compressor,saturation", "tapemellofi": "lofi,saturation",
        "efxfragments": "granular,glitch", "efxmotions": "modulation,tremolo", "efxrefract": "creative",
        "coldfire": "saturation", "dist": "saturation",
        "miniv": "synth,analog,bass", "jup8": "synth,analog,pad", "jupiter8": "synth,analog,pad", "prophet": "synth,analog",
        "obxa": "synth,analog", "cs80": "synth,analog,pad", "dx7": "synth,fm", "pianov": "piano", "stage73": "epiano",
        "wurliv": "epiano", "clavinetv": "epiano", "b3v": "organ", "farfisav": "organ", "voxcontinental": "organ",
        "pigments": "synth,wavetable", "analoglab": "synth", "junov": "synth,analog", "modularv": "synth,modular,analog",
        "buchla": "synth,modular", "synclavier": "synth,fm", "cmi": "sampler", "emulatorii": "sampler",
        "mellotron": "sampler,strings", "solinav": "strings,synth", "augmentedstrings": "strings", "augmentedvoices": "vocal,pad",
        // Native Instruments
        "massive": "synth,wavetable", "reaktor": "synth,modular", "kontakt": "sampler", "battery": "drums,sampler",
        "fm8": "synth,fm", "monark": "synth,analog,bass", "razor": "synth", "replika": "delay", "raum": "reverb",
        "phasis": "phaser", "choral": "chorus", "flair": "flanger", "supercharger": "compressor,saturation",
        "vc76": "compressor", "vc160": "compressor", "vc2a": "compressor", "solidbuscomp": "compressor", "solideq": "eq",
        "transientmaster": "transient", "driver": "saturation,filter", "guitarrig": "ampsim,multieffect",
        "super8": "synth,analog", "thegentleman": "piano", "thegiant": "piano", "thegrandeur": "piano", "themaverick": "piano",
        "scarbee": "epiano", "vintageorgans": "organ", "playbox": "sampler",
        // iZotope
        "ozone": "mastering,eq,limiter", "neutron": "channelstrip,eq,compressor", "nectar": "vocal,channelstrip",
        "rx": "restoration", "trash": "saturation", "vinyl": "lofi", "insight": "analyzer", "tonalbalance": "analyzer",
        "stutteredit": "glitch", "vocalsynth": "vocoder,vocal", "iris": "sampler,creative",
        // Waves
        "hdelay": "delay", "supertap": "delay", "hreverb": "reverb", "rverb": "reverb", "trueverb": "reverb",
        "abbeyroadplates": "reverb", "abbeyroadchambers": "reverb", "cla76": "compressor", "cla2a": "compressor",
        "cla3a": "compressor", "ssl": "channelstrip", "l1": "limiter", "l2": "limiter", "l3": "limiter",
        "c1": "compressor", "c4": "multiband", "c6": "multiband", "rcomp": "compressor", "req": "eq", "vcomp": "compressor",
        "doubler": "chorus,stereo", "metaflanger": "flanger", "mondomod": "modulation", "enigma": "phaser,modulation",
        "s1imager": "stereo", "vitamin": "stereo,multiband", "j37": "saturation,lofi", "kramermastertape": "saturation,delay",
        "abbeyroadsaturator": "saturation", "omnichannel": "channelstrip", "f6": "eq,multiband", "clavocals": "vocal,multieffect",
        "renaissance": "compressor", "maxxbass": "saturation",
        // UAD / analog
        "1176": "compressor", "la2a": "compressor", "fairchild": "compressor", "pultec": "eq", "neve": "channelstrip,eq",
        "api": "channelstrip,eq", "studera800": "saturation", "ampex": "saturation", "lexicon224": "reverb", "emt140": "reverb",
        "galaxytapeecho": "delay", "spaceecho": "delay", "ep34": "delay", "capitolchambers": "reverb", "pureplate": "reverb",
        // Eventide
        "h3000": "pitch,delay,multieffect", "h910": "pitch", "blackhole": "reverb", "shimmerverb": "reverb",
        "mangledverb": "reverb,saturation", "ultratap": "delay", "micropitch": "pitch,stereo", "instantphaser": "phaser",
        "instantflanger": "flanger", "omnipressor": "compressor", "ultrachannel": "channelstrip", "physion": "transient",
        "crushstation": "saturation", "tverb": "reverb", "sp2016": "reverb", "quadravox": "pitch", "splitead": "chorus",
        // Kilohearts / Xfer
        "phaseplant": "synth", "multipass": "multieffect", "snapheap": "multieffect", "disperser": "phaser,transient",
        "faturator": "saturation", "tapestop": "lofi", "trancegate": "glitch,tremolo", "serum": "synth,wavetable",
        "ott": "multiband,compressor", "lfotool": "tremolo,filter", "dimensionexpander": "stereo,chorus", "nerve": "drums",
        "cthulhu": "utility",
        // Baby Audio / Output
        "crystalline": "reverb", "spacedout": "delay,reverb", "supervhs": "lofi,chorus", "taip": "saturation",
        "smoothoperator": "eq,deesser", "parallelaggressor": "compressor,saturation", "comebackkid": "delay",
        "magicswitch": "chorus", "magicdice": "reverb,delay", "iheartwav": "lofi", "transit": "multieffect,glitch",
        "portal": "granular", "movement": "modulation,glitch", "thermal": "saturation", "arcade": "sampler",
        "exhale": "vocal,sampler", "analogstrings": "strings,pad", "signal": "pad,synth",
        // D16
        "decimort": "lofi,saturation", "devastor": "saturation,filter", "frontier": "limiter", "toraverb": "reverb",
        "sigmund": "delay", "repeater": "delay", "redoptor": "saturation", "syntorus": "chorus,flanger",
        "phasetone": "phaser", "antresol": "flanger", "nepheton": "drums", "drumazon": "drums", "nithonat": "drums",
        "punchbox": "drums", "lush101": "synth", "phoscyon": "bass,synth", "tekturon": "delay",
        // u-he
        "diva": "synth,analog", "repro": "synth,analog", "hive": "synth", "zebra": "synth", "bazille": "synth,modular,fm",
        "satin": "saturation,delay", "presswerk": "compressor", "colourcopy": "delay", "uhbikd": "delay",
        "uhbikf": "flanger,chorus", "uhbikp": "phaser", "uhbika": "reverb", "uhbikq": "eq", "uhbiks": "pitch,ringmod",
        "uhbikt": "tremolo", "uhbikg": "granular",
        // Misc. synths / instruments
        "omnisphere": "synth,pad", "keyscape": "piano,epiano", "trilian": "bass", "stylusrmx": "drums",
        "sylenth1": "synth", "vital": "synth,wavetable", "surge": "synth", "spire": "synth", "dune": "synth",
        "talunolx": "synth,analog", "talchorus": "chorus", "talreverb": "reverb",
        "taldac": "lofi", "talvocoder": "vocoder", "taldub": "delay", "talbassline": "bass,synth", "talsampler": "sampler",
        "talj8": "synth,analog", "obxd": "synth,analog", "dexed": "synth,fm", "helm": "synth", "odin": "synth",
        "addictivedrums": "drums", "addictivekeys": "piano", "superior": "drums", "ezdrummer": "drums", "bfd": "drums",
        "pianoteq": "piano,epiano", "labs": "sampler",
        // Misc. effects
        "fgx": "limiter,compressor", "vtm": "saturation", "vcc": "channelstrip,saturation", "freshair": "eq,saturation",
        "bxconsole": "channelstrip", "bxdigital": "eq", "bxmasterdesk": "mastering", "bxrockrack": "ampsim",
        "shadowhills": "compressor", "elysia": "compressor", "ampeg": "ampsim", "cl1b": "compressor", "pe1c": "eq",
        "saturationknob": "saturation", "console1": "channelstrip", "tsar": "reverb", "harmonics": "saturation",
        "vulf": "compressor,lofi", "lossy": "lofi", "tupe": "saturation", "wowcontrol": "lofi", "tonecontrol": "eq",
        "tremcontrol": "tremolo", "panpot": "stereo", "rc20": "lofi,saturation", "manipulator": "vocal,pitch",
        "gatekeeper": "tremolo,glitch", "comet": "reverb", "wider": "stereo", "nova": "eq,multiband",
        "kotelnikov": "compressor", "slickeq": "eq", "limiter6": "limiter", "molotok": "compressor", "dc8c": "compressor",
        "mjuc": "compressor", "sdrr": "saturation", "ivgi": "saturation", "dubstation": "delay", "roughrider": "compressor",
        "eos": "reverb", "ratshack": "delay,lofi", "soothe": "deesser,eq", "spiff": "transient", "shaperbox": "tremolo,filter,glitch",
        "volumeshaper": "tremolo,compressor", "panshaper": "tremolo,stereo", "filtershaper": "filter", "halftime": "glitch,lofi",
        "effectrix": "glitch", "turnado": "multieffect,glitch", "looperator": "glitch", "sketchcassette": "lofi,saturation,chorus",
        "shapeshifter": "compressor,saturation", "digitalis": "glitch,lofi", "midsidematrix": "stereo", "youlean": "analyzer",
        "span": "analyzer", "smartcomp": "compressor", "smarteq": "eq", "smartlimit": "limiter", "gullfoss": "eq",
        "auburn": "analyzer", "metric": "analyzer", "adptr": "analyzer", "bigsky": "reverb", "timeline": "delay",
        "mercury": "reverb", "deelay": "delay", "relayer": "delay", "lowender": "bass,saturation", "rbass": "saturation",
        // Apple
        "aumatrixreverb": "reverb", "aureverb2": "reverb", "audelay": "delay", "ausampledelay": "delay", "aupitch": "pitch",
        "aunewpitch": "pitch", "audistortion": "saturation", "audynamicsprocessor": "compressor,gate",
        "aupeaklimiter": "limiter", "aumultibandcompressor": "multiband,compressor", "augraphiceq": "eq",
        "aunbandeq": "eq", "auparametriceq": "eq", "aulowpass": "filter", "auhipass": "filter", "aubandpass": "filter",
        "auhighshelffilter": "eq,filter", "aulowshelffilter": "eq,filter", "ausampler": "sampler", "dlsmusicdevice": "sampler",
        "aunetsend": "utility", "auroundtripaac": "utility", "aufilter": "filter",
    ]

    // MARK: - Normalization

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func compact(_ s: String) -> String {
        String(fold(s).filter { $0.isLetter || $0.isNumber })
    }

    /// Splits "PhaseMistress Pro-Q3" → ["phase","mistress","pro","q3"]
    private static func tokens(_ s: String) -> [String] {
        var spaced = ""
        var prev: Character?
        for ch in s {
            if let p = prev, p.isLowercase, ch.isUppercase { spaced.append(" ") }
            spaced.append(ch)
            prev = ch
        }
        return fold(spaced).split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    // MARK: - Categories of a plugin

    private static var cache: [String: Set<String>] = [:]
    private static var userMap: [String: [String]] = loadUserMap()
    private static var emuCache: [String: [String]] = [:]

    static var userFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("AU Rack", isDirectory: true).appendingPathComponent("categories.json")
    }

    private static func loadUserMap() -> [String: [String]] {
        guard let data = try? Data(contentsOf: userFileURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return [:] }
        var out: [String: [String]] = [:]
        for (k, v) in dict { out[fold(k)] = v }
        return out
    }

    static var userEntryCount: Int { userMap.count }

    /// Imports a categories.json file (format { "Maker | Name": ["phaser", ..., "emulates: …"] }) and
    /// MERGES it into the user file: new plugins are added, plugins already present are replaced
    /// (correction), all the others are kept. Returns (added, updated, total).
    @discardableResult
    static func importUserFile(from url: URL) throws -> (added: Int, updated: Int, total: Int) {
        let data = try Data(contentsOf: url)
        guard let incoming = try JSONSerialization.jsonObject(with: data) as? [String: [String]] else {
            throw NSError(domain: "AURack", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L("Expected format: { \"Maker | Name\": [\"category\", …] }")])
        }
        var merged: [String: [String]] = [:]
        if let old = try? Data(contentsOf: userFileURL),
           let dict = try? JSONSerialization.jsonObject(with: old) as? [String: [String]] { merged = dict }
        // Match keys case/accent-insensitively so a corrected entry replaces the old one.
        var existing: [String: String] = [:]
        for k in merged.keys { existing[fold(k)] = k }
        var added = 0, updated = 0
        for (k, v) in incoming {
            if let oldKey = existing[fold(k)] { merged.removeValue(forKey: oldKey); updated += 1 } else { added += 1 }
            merged[k] = v
            existing[fold(k)] = k
        }
        try FileManager.default.createDirectory(at: userFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let out = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: userFileURL, options: .atomic)
        reloadUserFile()
        return (added, updated, merged.count)
    }

    /// Forgets every imported AI category (built-in knowledge stays).
    static func resetUserFile() throws {
        if FileManager.default.fileExists(atPath: userFileURL.path) {
            try FileManager.default.removeItem(at: userFileURL)
        }
        reloadUserFile()
    }

    private static func reloadUserFile() {
        userMap = loadUserMap()
        cache.removeAll()
        emuCache.removeAll()
    }

    static func key(for c: AVAudioUnitComponent) -> String { "\(c.manufacturerName) | \(c.name)" }

    static func categories(for c: AVAudioUnitComponent) -> Set<String> {
        let k = key(for: c)
        if let hit = cache[k] { return hit }
        var ids = Set<String>()

        // 1. Imported AI file — authoritative: when it classifies a plugin, the guesses below are skipped
        //    (so a heuristic slip such as "JE8086" → drums because of "808" cannot creep back in).
        let userCats = (userMap[fold(k)] ?? userMap[fold(c.name)] ?? []).filter { !$0.lowercased().hasPrefix("emulates:") }
        ids.formUnion(userCats)
        if !userCats.isEmpty { return finish(ids, key: k) }

        // 2. Known-plugin database
        let comp = compact(c.name)
        let toks = Set(tokens(c.name))
        for (key, cats) in known {
            let hit = key.count < 4 ? (toks.contains(key) || comp == key) : comp.contains(key)
            if hit { ids.formUnion(cats.split(separator: ",").map(String.init)) }
        }

        // 3. AU tags declared by the plugin
        for tag in c.allTagNames {
            ids.formUnion(categoryIDs(matching: fold(tag), strict: true))
        }

        // 4. Name heuristics
        for (pattern, cat) in namePatterns {
            if pattern.hasPrefix("=") {
                if toks.contains(String(pattern.dropFirst())) { ids.insert(cat) }
            } else if comp.contains(pattern) {
                ids.insert(cat)
            }
        }

        return finish(ids, key: k)
    }

    /// Adds parent families (phaser → modulation, analog → synth → instrument…) and caches.
    private static func finish(_ found: Set<String>, key k: String) -> Set<String> {
        var ids = found.filter { byID[$0] != nil }
        var frontier = Array(ids)
        while let id = frontier.popLast() {
            if let p = byID[id]?.parent, !ids.contains(p) { ids.insert(p); frontier.append(p) }
        }
        cache[k] = ids
        return ids
    }

    // MARK: - Categories matching a query

    /// `term` must already be normalized. strict = exact synonym match (used for AU tags).
    static func categoryIDs(matching term: String, strict: Bool = false) -> Set<String> {
        guard term.count >= 2 else { return [] }
        var out = Set<String>()
        for (id, syn) in foldedSynonyms {
            if syn == term {
                out.insert(id)
            } else if !strict {
                if term.count >= 3 && syn.hasPrefix(term) { out.insert(id) }             // "phas" → phaser
                else if syn.count >= 4 && term.hasPrefix(syn) { out.insert(id) }        // "phasers" → phaser
            }
        }
        return out
    }

    /// Readable labels of the categories matched by a query.
    static func labels(for ids: Set<String>) -> String {
        ids.compactMap { byID[$0].map { L($0.label) } }.sorted().prefix(4).joined(separator: ", ")
    }

    static func shortLabel(for c: AVAudioUnitComponent, among ids: Set<String>) -> String {
        let mine = categories(for: c).intersection(ids)
        return mine.compactMap { byID[$0].map { L($0.label) } }.sorted().first ?? ""
    }

    // MARK: - Emulations (plugins named differently from the gear they model)

    /// Key = name compacted (letters/digits, folded); value = emulated gear, comma-separated.
    /// Only well-documented emulations; anything else comes from the imported AI file
    /// ("emulates: …" entries), so any maker can be covered.
    private static let emulations: [String: String] = [
        // Arturia V Collection (names abbreviate the original)
        "jup8v": "Roland Jupiter-8 (JP-8)", "jup8000v": "Roland JP-8000, Roland JP-8080", "jun6v": "Roland Juno-6 (JU-6)", "miniv": "Moog Minimoog Model D",
        "semv": "Oberheim SEM", "prophetv": "Sequential Prophet-5, Prophet VS", "prophet5v": "Sequential Prophet-5",
        "obxav": "Oberheim OB-Xa", "cs80v": "Yamaha CS-80", "dx7v": "Yamaha DX7", "matrix12v": "Oberheim Matrix-12",
        "synclavierv": "New England Digital Synclavier", "emulatoriiv": "E-mu Emulator II", "cmiv": "Fairlight CMI",
        "buchlaeaselv": "Buchla Music Easel", "modularv": "Moog Modular (System 55)", "2600v": "ARP 2600",
        "sq80v": "Ensoniq SQ-80", "vocoderv": "Moog / Bode vocoder", "farfisav": "Farfisa organ",
        "voxcontinentalv": "Vox Continental organ", "b3v": "Hammond B-3 organ, Leslie", "stage73v": "Fender Rhodes Stage 73",
        "wurliv": "Wurlitzer 200A", "clavinetv": "Hohner Clavinet D6", "solinav": "ARP Solina String Ensemble",
        "mellotronv": "Mellotron M400", "ms20v": "Korg MS-20", "czv": "Casio CZ-101", "synthiv": "EMS Synthi AKS",
        // Roland model codes (Roland Cloud names say "Jupiter", players type "JP")
        "jupiter8": "Roland Jupiter-8 (JP-8)", "jupiter6": "Roland Jupiter-6 (JP-6)", "jupiter4": "Roland Jupiter-4 (JP-4)",
        // The Usual Suspects (gearmulator, DSP-level)
        "osirus": "Access Virus A, Access Virus B, Access Virus C",
        "ostirus": "Access Virus TI, Virus TI2, Virus Snow",
        "vavra": "Waldorf microQ",
        "xenia": "Waldorf Microwave II, Waldorf Microwave XT",
        "nodalred": "Clavia Nord Lead 2X, Nord Rack 2X",
        "je8086": "Roland JP-8000, Roland JP-8080",
        // D16 Group
        "phoscyon": "Roland TB-303", "nepheton": "Roland TR-808", "drumazon": "Roland TR-909",
        "lush101": "Roland SH-101 (inspired)", "decimort": "Akai S950, E-mu SP-1200 (vintage sampler converters)",
        // TAL
        "talunolx": "Roland Juno-60", "taluno62": "Roland Juno-60", "talj8": "Roland Jupiter-8 (JP-8)",
        "talbassline": "Roland SH-101", "talpha": "Roland Alpha Juno", "talchoruslx": "Roland Juno-60 chorus",
        // Softube
        "model72": "Moog Minimoog Model D", "model77": "Yamaha CS-80", "model80": "Sequential Prophet-5",
        "model82": "Roland SH-101", "model84": "Roland Juno-106",
        // Cherry Audio
        "miniverse": "Moog Minimoog Model D", "ca2600": "ARP 2600", "gx80": "Yamaha CS-80", "mercury4": "Roland Jupiter-4 (JP-4)",
        "memorymode": "Moog Memorymoog", "ps3300": "Korg PS-3300", "dco106": "Roland Juno-106",
        "wurlybird": "Wurlitzer 140B electric piano", "elkax": "Elka Synthex", "stardust201": "Roland RE-201 Space Echo",
        // GForce
        "oddity": "ARP Odyssey", "minimonsta": "Moog Minimoog", "mtron": "Mellotron",
        // u-he
        "repro": "Sequential Prophet-5, Sequential Pro-One",
        "diva": "Moog Minimoog, Roland Jupiter-8, Roland Juno-60, Korg MS-20, Prophet-5 (component models)",
        "tyrelln6": "Roland Juno-60 (inspired)",
        // Native Instruments
        "monark": "Moog Minimoog", "vc76": "Universal Audio 1176", "vc2a": "Teletronix LA-2A", "vc160": "dbx 160",
        "passiveeq": "Manley Massive Passive", "solidbuscomp": "SSL G-Series bus compressor",
        "soliddynamics": "SSL 4000 channel dynamics", "solideq": "SSL 4000 E/G EQ",
        "rc24": "Lexicon 224", "rc48": "Lexicon 480L",
        // Arturia FX
        "compfet76": "Universal Audio 1176", "compvca65": "dbx 165", "comptubesta": "Gates Sta-Level",
        "pre1973": "Neve 1073", "pretridaa": "Trident A-Range", "prev76": "Telefunken V76",
        "revplate140": "EMT 140 plate", "revlx24": "Lexicon 224XL", "delaytape201": "Roland RE-201 Space Echo",
        "delaymemorybrigade": "Electro-Harmonix Memory Man", "chorusjun6": "Roland Juno-6 chorus",
        "flangerbl20": "Bel BF-20 flanger", "phaserbitron": "Mu-Tron Bi-Phase", "filtermini": "Moog Minimoog filter",
        "filtersem": "Oberheim SEM filter", "filterm12": "Oberheim Matrix-12 filter", "eqsitral295": "Siemens Sitral W295",
        // Soundtoys
        "echoboy": "Roland RE-201 Space Echo, Maestro Echoplex EP-3, Binson Echorec (echo styles)",
        "primaltap": "Lexicon PCM 42", "littleplate": "EMT 140 plate", "devilloc": "Shure Level-Loc",
        "radiator": "Altec 1567A", "decapitator": "Ampex 350, Neve, API, Thermionic Culture Vulture (saturation models)",
        // Valhalla
        "vintageverb": "Lexicon 224, EMT 250 (70s/80s digital reverbs, inspired)",
        // Waves
        "puigtec": "Pultec EQP-1A, Pultec MEQ-5", "puigchild": "Fairchild 660, Fairchild 670",
        "kramerpie": "Pye compressor", "kramermastertape": "Ampex 350 tape machine",
        // Others
        "obxd": "Oberheim OB-X", "dexed": "Yamaha DX7", "synth1": "Clavia Nord Lead 2 (inspired)",
        "abl3": "Roland TB-303", "thelegend": "Moog Minimoog", "obsession": "Oberheim OB-Xa",
        "chipsynthmd": "Sega Mega Drive / Genesis (YM2612)", "chipsynthsfc": "Super Nintendo (SPC700)",
        "chipsynthops7": "Yamaha DX7", "galaxytapeecho": "Roland RE-201 Space Echo", "res09": "Roland RS-09",
        "cheezemachine": "ARP Solina string ensemble (string machines)",
    ]

    /// Gear a plugin emulates: built-in table + "emulates: …" entries of the imported AI file.
    static func emulates(_ c: AVAudioUnitComponent) -> [String] {
        let k = key(for: c)
        if let hit = emuCache[k] { return hit }
        var out: [String] = []
        if let user = userMap[fold(k)] ?? userMap[fold(c.name)] {
            for e in user where e.lowercased().hasPrefix("emulates:") {
                out += e.dropFirst("emulates:".count).split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
        }
        let comp = compact(c.name)
        for (key, gear) in emulations {
            let hit = key.count < 4 ? (Set(tokens(c.name)).contains(key) || comp == key) : comp.contains(key)
            if hit { out += gear.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        }
        var seen = Set<String>()
        out = out.filter { seen.insert(fold($0)).inserted }
        emuCache[k] = out
        return out
    }

    /// First emulated gear matching every term of a query (already folded), nil if none.
    /// "virus" → "Access Virus TI"; "tb303" / "303" → "Roland TB-303"; "roland" → any Roland model.
    static func emulationMatch(_ c: AVAudioUnitComponent, terms: [String]) -> String? {
        let gear = emulates(c)
        guard !gear.isEmpty else { return nil }
        for g in gear {
            let f = fold(g), comp = compact(g)
            let toks = Set(tokens(g))
            let all = terms.allSatisfy { t in
                if t.count <= 2 { return toks.contains(t) }
                let ct = compact(t)
                return f.contains(t) || (ct.count >= 3 && comp.contains(ct))
            }
            if all { return g }
        }
        return nil
    }

    /// "The Usual Suspects" → "tus", "Universal Audio" → "ua" (makers are often searched by initials).
    static func makerInitials(_ maker: String) -> String {
        let words = fold(maker).split(whereSeparator: { !($0.isLetter || $0.isNumber) })
        guard words.count >= 2 else { return "" }
        return String(words.compactMap { $0.first })
    }

    /// Category ids, for the AI prompt.
    static var allIDs: [String] { all.map { $0.id } }
}
