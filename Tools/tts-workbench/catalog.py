"""Models the workbench can run, and validation of their settings.

Each option maps to one command-line flag. Only the options listed for a model
are shown for it and passed to it.
"""

import re

KOKORO_VOICES = [
    "af_heart", "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore",
    "af_nicole", "af_nova", "af_river", "af_sarah", "af_sky", "am_adam",
    "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx",
    "am_puck", "am_santa", "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
    "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
]
# 21 English-trained voices plus five recorded in their own language (PocketTTS.md).
POCKET_VOICES = [
    "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "eve",
    "fantine", "george", "jane", "javert", "jean", "marius", "mary", "michael", "paul",
    "peter_yearsley", "stuart_bell", "vera", "estelle", "lola", "juergen", "rafael", "giovanni",
]
SEED = {"flag": "--seed", "label": "Seed", "type": "int", "min": 0, "max": 2**31 - 1}

# FluidAudio values come from v0.18.5's `fluidaudiocli tts --help` and its TTS sources.
MODELS = [
    {
        "engine": "fluidaudio", "id": "kokoro-ane", "name": "Kokoro 82M",
        "note": "What uttr uses today. Synthesizes each chunk at once (no streaming).",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "choices": KOKORO_VOICES, "default": "af_heart", "sweep": True},
            {"flag": "--kokoro-version", "label": "Architecture", "type": "choice",
             "choices": ["legacy", "v3"], "default": "legacy", "hint": "v3 needs macOS 15+"},
        ],
    },
    {
        "engine": "fluidaudio", "id": "chatterbox-nano", "name": "Chatterbox Nano 110M", "badge": "beta",
        "note": "Distilled Chatterbox, English. Inline tags such as [laugh], [chuckle], [sigh]. macOS 15+, ~711 MB.",
        "options": [
            dict(SEED, default=42),
            {"flag": "--extended-output", "label": "~30 s output (extra ~280 MB download)", "type": "flag", "default": False},
        ],
    },
    {
        "engine": "fluidaudio", "id": "pocket", "name": "PocketTTS",
        "note": "Streaming autoregressive model; the CLI writes the whole file, so streaming latency isn't visible here.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "choices": POCKET_VOICES, "default": "alba", "sweep": True,
             "hint": "estelle, lola, juergen, rafael and giovanni suit their own language pack"},
            {"flag": "--language", "label": "Language pack", "type": "choice", "default": "english",
             "choices": ["english", "french_24l", "german", "german_24l", "italian", "italian_24l",
                         "portuguese", "portuguese_24l", "spanish", "spanish_24l"]},
            {"flag": "--temperature", "label": "Temperature", "type": "float", "min": 0.0, "max": 2.0,
             "step": 0.05, "default": 0.7},
            dict(SEED, default=None, hint="blank = random"),
        ],
    },
    {
        "engine": "fluidaudio", "id": "pocket-small", "name": "PocketTTS small / Phonon 31M",
        "note": "Small Pocket models on the Neural Engine. macOS 15+.",
        "options": [
            {"flag": "--model", "label": "Model", "type": "choice", "default": "phonon",
             "choices": ["phonon", "18m", "7m", "2m", "18m-refl", "7m-refl", "2m-refl"]},
            {"flag": "--voice", "label": "Voices", "type": "text", "default": "", "sweep": True,
             "hint": "blank = model default; comma-separate to try several (Phonon: en_us_Easton …)"},
            {"flag": "--temperature", "label": "Temperature", "type": "float", "min": 0.0, "max": 2.0,
             "step": 0.05, "default": None, "hint": "blank = model default"},
            dict(SEED, default=None, hint="blank = random"),
        ],
    },
    {
        "engine": "fluidaudio", "id": "supertonic3", "name": "Supertonic-3",
        "note": "Tiny and very fast, 31 languages, 44.1 kHz. OpenRAIL-M licence.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "default": "M1", "sweep": True,
             "choices": ["M1", "M2", "M3", "M4", "M5", "F1", "F2", "F3", "F4", "F5"]},
            {"flag": "--lang", "label": "Language", "type": "text", "default": "en", "hint": "ISO-639-1"},
            {"flag": "--speed", "label": "Duration multiplier", "type": "float", "min": 0.5, "max": 2.0,
             "step": 0.05, "default": 1.05},
            {"flag": "--total-steps", "label": "Denoising steps", "type": "int", "min": 1, "max": 64, "default": 8},
        ],
    },
    {
        "engine": "fluidaudio", "id": "paradee", "name": "Paradee 8M", "badge": "beta",
        "note": "Kokoro distilled to 11 MB. The voice's language reads the text.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "default": "af_heart", "sweep": True,
             "choices": ["af_heart", "bf_isabella", "am_puck", "bm_fable", "hf_alpha", "hm_omega", "ff_siwis", "em_alex"]},
            {"flag": "--speed", "label": "Speech rate", "type": "float", "min": 0.5, "max": 2.0, "step": 0.05, "default": 1.0},
            {"flag": "--variant", "label": "Weights", "type": "choice", "choices": ["int8", "fp32"], "default": "int8"},
            dict(SEED, default=0),
        ],
    },
    {
        "engine": "fluidaudio", "id": "neutts", "name": "NeuTTS-2E", "badge": "beta",
        "note": "Emotional speech with four speakers. macOS 15+.",
        "options": [
            {"flag": "--voice", "label": "Speaker", "type": "choice", "default": "emily", "sweep": True,
             "choices": ["emily", "paul", "sophie", "steven"]},
            {"flag": "--emotion", "label": "Emotion", "type": "choice", "default": "neutral", "sweep": True,
             "choices": ["neutral", "happy", "sad", "angry", "fearful", "disgusted", "surprised"]},
            dict(SEED, default=1234),
        ],
    },
    {
        "engine": "fluidaudio", "id": "chatterbox", "name": "Chatterbox Multilingual 520M", "badge": "slow",
        "note": "18 languages, ~2.3 GB, about 1× real time on recent Macs.",
        "options": [
            {"flag": "--lang", "label": "Language", "type": "text", "default": "en", "hint": "e.g. en, de, fr, es"},
            dict(SEED, default=42),
        ],
    },
]

# uttr's expressive presets, run through mlx-audio's Python generator. Repos
# match Swift/Speech/SpeechModels.swift; voices and defaults match uttr's.
# Weights download on a model's first run.
TEMPERATURE = {"flag": "--temperature", "label": "Temperature", "type": "float", "min": 0.0, "max": 2.0,
               "step": 0.05, "default": None, "hint": "blank = model default"}
MODELS += [
    {
        "engine": "mlx-audio", "id": "mlx.chatterbox-turbo", "name": "Chatterbox Turbo",
        "repo": "mlx-community/chatterbox-turbo-8bit",
        "note": "uttr's expressive default. About 1.2 GB on first use.",
        "options": [dict(TEMPERATURE)],
    },
    {
        "engine": "mlx-audio", "id": "mlx.chatterbox", "name": "Chatterbox", "badge": "slow",
        "repo": "mlx-community/chatterbox-fp16",
        "note": "Full Chatterbox with emotion exaggeration. About 3 GB on first use.",
        "options": [
            {"flag": "--exaggeration", "label": "Exaggeration", "type": "float", "min": 0.0, "max": 2.0, "step": 0.05, "default": 0.5},
            {"flag": "--cfg_scale", "label": "Guidance", "type": "float", "min": 0.0, "max": 3.0, "step": 0.05,
             "default": None, "hint": "blank = model default"},
            dict(TEMPERATURE),
        ],
    },
    {
        "engine": "mlx-audio", "id": "mlx.qwen3-customvoice", "name": "Qwen3-TTS 0.6B CustomVoice",
        "repo": "mlx-community/Qwen3-TTS-12Hz-0.6B-CustomVoice-bf16",
        "note": "Named speakers with an optional style instruction. About 2.5 GB on first use.",
        "options": [
            {"flag": "--voice", "label": "Speakers", "type": "text", "default": "Ryan", "sweep": True,
             "hint": "e.g. Ryan, Vivian, Serena; comma-separate to try several"},
            {"flag": "--instruct", "label": "Style", "type": "prose", "default": "",
             "hint": "optional, e.g. \"cheerful and quick\""},
        ],
    },
    {
        "engine": "mlx-audio", "id": "mlx.qwen3-voicedesign", "name": "Qwen3-TTS 1.7B VoiceDesign", "badge": "large",
        "repo": "mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16",
        "note": "Describe the voice you want. About 4.5 GB on first use.",
        "options": [
            {"flag": "--instruct", "label": "Voice", "type": "prose",
             "default": "A warm, articulate audiobook narrator with a calm, measured pace who lets emotion come through in dialogue."},
        ],
    },
    {
        "engine": "mlx-audio", "id": "mlx.orpheus", "name": "Orpheus 3B (4-bit)",
        "repo": "mlx-community/orpheus-3b-0.1-ft-4bit",
        "note": "Expressive, with eight voices. About 2 GB on first use.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "default": "tara", "sweep": True,
             "choices": ["tara", "leah", "jess", "leo", "dan", "mia", "zac", "zoe"]},
            dict(TEMPERATURE),
        ],
    },
    {
        "engine": "mlx-audio", "id": "mlx.marvis", "name": "Marvis 250M",
        "repo": "Marvis-AI/marvis-tts-250m-v0.2-MLX-8bit",
        "note": "Small conversational model. About 1 GB on first use.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "default": "conversational_a", "sweep": True,
             "choices": ["conversational_a", "conversational_b"]},
        ],
    },
]
MODELS_BY_ID = {m["id"]: m for m in MODELS}
SAFE_TEXT_OPTION = re.compile(r"^[A-Za-z0-9_.\-]{0,64}$")
MAX_PROSE = 300


class BadRequest(Exception):
    pass


def normalize_options(model, raw_options):
    """Validates options against the catalog and returns {flag: value}; unknown
    flags are dropped and blank values left out."""
    values = {}
    for option in model["options"]:
        value = raw_options.get(option["flag"], option.get("default"))
        kind = option["type"]
        if kind == "flag":
            if value is True:
                values[option["flag"]] = True
            continue
        if value is None or value == "":
            continue
        if kind == "choice":
            if value not in option["choices"]:
                raise BadRequest("%s: unsupported value %r" % (option["label"], value))
        elif kind in ("int", "float"):
            try:
                number = int(value) if kind == "int" else float(value)
            except (TypeError, ValueError):
                raise BadRequest("%s must be a number" % option["label"])
            if not option["min"] <= number <= option["max"]:
                raise BadRequest("%s must be between %s and %s" % (option["label"], option["min"], option["max"]))
            value = number
        elif kind == "prose":
            # Free text such as a style instruction. It is passed as one argument,
            # never through a shell, so only length and control characters matter.
            if not isinstance(value, str) or len(value) > MAX_PROSE or any(ord(c) < 32 for c in value):
                raise BadRequest("%s must be plain text up to %d characters" % (option["label"], MAX_PROSE))
        elif kind == "text":
            if not isinstance(value, str) or not SAFE_TEXT_OPTION.match(value):
                raise BadRequest("%s may only use letters, digits, '.', '_' and '-'" % option["label"])
        values[option["flag"]] = value
    return values


def build_args(model, raw_options):
    """Turns validated options into command-line flags."""
    args = []
    for flag, value in normalize_options(model, raw_options).items():
        args += [flag] if value is True else [flag, str(value)]
    return args


# Models whose engine is measured honestly by the benchmark runner, and the
# ones the warm helper can keep loaded.
WARM_MODELS = {"kokoro-ane", "supertonic3", "chatterbox-nano"}
for _model in MODELS:
    _model["benchmark"] = _model["engine"] == "fluidaudio"
    _model["warm"] = _model["id"] in WARM_MODELS

# Fixed texts for the Benchmark tab. Change the id whenever a text changes, so
# saved reports never compare different inputs under the same name.
BENCHMARK_SUITE = {
    "id": "read-aloud-v1",
    "texts": [
        {
            "id": "short", "label": "Short sentence",
            "text": "Honestly, I didn't expect the build to pass on the first try. "
                    "Let's ship it before anything else breaks.",
        },
        {
            "id": "paragraph", "label": "Paragraph",
            "text": "Select text in any app and press Option R to hear it. The first sentence should start "
                    "quickly, and the rest should follow without gaps. Long passages are split into chunks, "
                    "so synthesis stays a step ahead of playback. If you press Option R again, reading stops "
                    "right away, and starting a dictation always takes priority over speech.",
        },
        {
            "id": "long", "label": "Long passage",
            "text": "The lighthouse on the north point was built in 1871, after two winters in which the "
                    "harbour lost more boats than it launched. For most of a century a keeper climbed its "
                    "ninety-four steps every evening, trimmed the wick, and wound the clockwork that turned "
                    "the lens. The log books survive, and they are less romantic than you might hope. They "
                    "record the weather, the oil used, the ships that passed, and, now and then, a complaint "
                    "about the gulls.\n\n"
                    "Automation arrived in 1968. The keeper's cottage became a small museum, and the light "
                    "itself was replaced by a lamp that could run for months without anyone touching it. "
                    "Visitors still ask whether the place feels lonely. The guides usually answer with a line "
                    "from the last keeper's final entry: \"Light lit at dusk. Wind easing. Nothing further "
                    "to report.\"\n\n"
                    "What strikes most people is how ordinary the work was. It was careful, repetitive, and "
                    "mostly invisible, which is exactly what made it matter. A light that works is one nobody "
                    "notices, right up until the night they need it.",
        },
    ],
}

# Ways to split text for the Latency tab. The helper applies them with uttr's
# own sentence splitter (see helper/Sources/TTSHelper/Chunking.swift).
CHUNKING = [
    {"id": "uttr", "label": "uttr today", "spec": {"cap": 300, "leading": []},
     "detail": "Sentences; a sentence over 300 characters splits at a word."},
    {"id": "first-40", "label": "Short first chunk, 40", "spec": {"cap": 300, "leading": [40]},
     "detail": "The first chunk is cut at a clause (or word) within 40 characters, then as uttr."},
    {"id": "first-60", "label": "Short first chunk, 60", "spec": {"cap": 300, "leading": [60]},
     "detail": "The first chunk is cut at a clause (or word) within 60 characters, then as uttr."},
    {"id": "first-80", "label": "Short first chunk, 80", "spec": {"cap": 300, "leading": [80]},
     "detail": "The first chunk is cut at a clause (or word) within 80 characters, then as uttr."},
    {"id": "ramp", "label": "Ramp 60 → 120", "spec": {"cap": 300, "leading": [60, 120]},
     "detail": "The first chunk within 60 characters and the second within 120, then as uttr."},
    {"id": "cap-150", "label": "Shorter cap, 150", "spec": {"cap": 150, "leading": []},
     "detail": "As uttr, but any chunk over 150 characters splits at a word."},
    {"id": "whole", "label": "Whole text", "spec": {"whole": True},
     "detail": "No splitting: the whole text is synthesized before any audio plays."},
]
CHUNKING_BY_ID = {c["id"]: c for c in CHUNKING}
