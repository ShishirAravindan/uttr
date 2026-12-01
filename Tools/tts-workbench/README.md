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
uv run Tools/tts-workbench/server.py    # http://127.0.0.1:8765
```

`server.py` declares its (empty) dependencies inline, so `uv run` needs no
project setup, and `Tools/tts-workbench/server.py` runs it through uv directly.
`python3 Tools/tts-workbench/server.py` works too.

`setup.sh <tag>` builds another FluidAudio release. To use a CLI you built
elsewhere, pass `--cli /path/to/fluidaudiocli` or set `FLUIDAUDIO_CLI`. The
server uses only the Python standard library and listens on 127.0.0.1 only.

## Controls

- **Global:** playback speed, keep pitch, and volume apply to every player.
  "Seed for all" overrides the seed only for models that take one.
- **Voice sweeps:** voice settings (and NeuTTS emotions) are multi-selects, so
  one Generate can cover every voice. The people icons in the Models header
  pick every voice, or only the default, for all selected models. Each
  combination runs as its own job, and Generate shows the total. PocketTTS
  small takes a comma-separated voice list because its voices depend on the
  downloaded model.
- **Per model:** only the flags that backend accepts are shown and sent.
  Selections, settings and text persist in the browser.
- **Results:** each Generate adds a run. "Play latest in sequence" plays the
  newest run in model order; starting one player pauses the others. Each
  result can be run again, downloaded, or removed; removing a result or a run
  deletes its folder under `runs/`. Clear deletes every folder in `runs/`,
  including earlier sessions, after a confirmation.
- **Table view:** the grid and table icons switch between cards and a table
  of every result, sortable by any column (missing values sort last), with a
  play button per row.
- **Icons:** controls and timings are icons; hover or focus one for its label.
  The info button opens a legend explaining each timing.

## Reading the numbers

Release builds of the CLI send their timing logs to the macOS unified log, not
the terminal, so the server always passes `--metrics` and reads the JSON it
writes. For Kokoro and PocketTTS, `--metrics` also transcribes the output with
Parakeet to report WER (Parakeet downloads once); that adds to Wall but not to
Load or Synth. PocketTTS small reports no timings, so only audio length and
Wall show for it.

**Memory** is the CLI process's peak resident memory, read when the process
exits. For Kokoro and PocketTTS it includes the Parakeet check, and memory the
Neural Engine holds may not be fully counted, so treat it as a rough
comparison.

- Each run is a fresh CLI process, so **Load** is paid every time. uttr keeps a
  loaded voice, so **Synth** is closer to what a warm read costs.
- The first run of a model downloads and compiles it; run it twice.
- The CLI writes whole files, so PocketTTS's streaming time to first audio does
  not show here; its Synth is the full-file time.
- Chatterbox Turbo and Qwen3-TTS are not in FluidAudio. Compare them through
  uttr's Read Aloud settings with the same text.

## Model storage

FluidAudio keeps TTS models in `~/.cache/fluidaudio/Models/` and ASR models
(Parakeet, used for WER) in `~/Library/Application Support/FluidAudio/Models/`.
They stay until deleted. uttr isn't sandboxed and uses FluidAudio's defaults
for Kokoro and Parakeet, so it shares those folders. Note that FluidAudio
0.18.5 replaces cached Kokoro bundles that lack newer shape metadata, so
running Kokoro here can update the files uttr loads.

Models needing a reference recording (StyleTTS2, LuxTTS) and Inflect are left
out. Outputs, the command and the log for each run are kept under `runs/`
(ignored).
