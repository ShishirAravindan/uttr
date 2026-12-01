# TTS workbench (proof of concept)

A local page for listening to FluidAudio's TTS models side by side before
deciding whether uttr should adopt one. It is not part of the app build.

Paste text or pick a preset, tick the models to compare, and Generate. The
server calls `fluidaudiocli tts` once per model, one at a time, and the page
plays each WAV with the reported load, synthesis, audio length, RTFx and wall
time.

## Run

```bash
Tools/tts-workbench/setup.sh            # clones FluidAudio v0.18.5 into .fluidaudio/ and builds the CLI
python3 Tools/tts-workbench/server.py   # http://127.0.0.1:8765
```

`setup.sh <tag>` builds another FluidAudio release. To use a CLI you built
elsewhere, pass `--cli /path/to/fluidaudiocli` or set `FLUIDAUDIO_CLI`. The
server needs only the python3 that ships with the Xcode command-line tools and
listens on 127.0.0.1 only.

## Controls

- **Global:** playback speed, keep pitch, and volume apply to every player.
  "Seed for all" overrides the seed only for models that take one. "ASR check"
  passes `--metrics`, which transcribes each output to report WER (slower;
  downloads Parakeet once).
- **Per model:** only the flags that backend accepts are shown and sent.
  Selections, settings and text persist in the browser.
- **Results:** each Generate adds a batch. "Play latest in sequence" plays the
  newest batch in model order; starting one player pauses the others.

## Reading the numbers

- Each run is a fresh CLI process, so **Load** is paid every time. uttr keeps a
  loaded voice, so **Synth** is closer to what a warm read costs.
- The first run of a model downloads and compiles it; run it twice.
- The CLI writes whole files, so PocketTTS's streaming time to first audio does
  not show here; its Synth is the full-file time.
- Chatterbox Turbo and Qwen3-TTS are not in FluidAudio. Compare them through
  uttr's Read Aloud settings with the same text.

Models needing a reference recording (StyleTTS2, LuxTTS) and Inflect are left
out. Outputs, the command and the log for each run are kept under `runs/`
(ignored).
