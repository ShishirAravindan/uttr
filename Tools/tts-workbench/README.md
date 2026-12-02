# TTS workbench (proof of concept)

A local page for deciding whether uttr's read-aloud should adopt one of
FluidAudio's TTS models, heard next to uttr's own expressive voices, and for
tuning how read-aloud splits text. It is not part of the app build. Its views
answer different questions:

- **Listen:** which voice sounds right? Try any text on any voice, sweep
  voices, and compare by ear.
- **Benchmark:** is a model fast and light enough? Fixed texts, default
  settings and repeated samples, summarized as medians.
- **Latency:** how should uttr split text so the first sound comes quickly
  and playback never waits? Real warm per-chunk timings, replayed through
  uttr's read-aloud pipeline.

The Benchmark view measures models, not uttr. Selection reading, chunking in
the app, Stop and restart, and idle unloading are measured inside uttr (see
the read-aloud benchmark in the backlog).

## Run

```bash
Tools/tts-workbench/setup.sh            # clones FluidAudio v0.18.5 into .fluidaudio/ and builds the CLI
uv run Tools/tts-workbench/server.py    # http://127.0.0.1:8765
```

`server.py` declares its (empty) dependencies inline, so `uv run` needs no
project setup, and `Tools/tts-workbench/server.py` runs it through uv directly.
`python3 Tools/tts-workbench/server.py` works too.

`setup.sh` also builds the warm helper (`helper/`, a small Swift program
that keeps one FluidAudio model loaded and answers JSON requests on stdin)
against the same checkout. It needs macOS 15; without it, the workbench runs
and Benchmark offers only cold runs. The helper's log goes to `helper.log`.

`setup.sh <tag>` builds another FluidAudio release. To use a CLI you built
elsewhere, pass `--cli /path/to/fluidaudiocli` or set `FLUIDAUDIO_CLI`. The
server uses only the Python standard library and listens on 127.0.0.1 only.

## Listen

- **Engines:** FluidAudio models run through `fluidaudiocli`. uttr's six
  expressive presets (Chatterbox Turbo, Chatterbox, Qwen3-TTS CustomVoice and
  VoiceDesign, Orpheus, Marvis) run through Python mlx-audio with `uv tool run`.
  They use the same weights as uttr but a different runtime, so they are for
  listening only and stay out of Benchmark. The header shows whether each
  engine is ready; mlx-audio needs an Apple silicon Mac and `uv` on `PATH`.
- **Playback:** speed, keep pitch, and volume apply to every player.
- **Models:** only the flags each backend accepts are shown and sent. "Seed for
  all" overrides the seed only for models that take one. Voice settings (and
  NeuTTS emotions) are multi-selects; the people icons pick every voice, or
  only the default, for all selected models. Each combination runs as its own
  job, and Generate shows the total. PocketTTS small takes a comma-separated
  voice list because its voices depend on the downloaded model.
- **Results:** each Generate adds a run of cards. "Play latest in sequence"
  plays the newest run in model order; starting one player pauses the others.
  Each result can be run again, downloaded, or removed; removing a result or a
  run deletes its folder under `runs/`. Clear deletes every folder in `runs/`,
  including earlier sessions, after a confirmation.
- **Blind head-to-head:** the crossed-swords icon on a finished run ranks its
  results by ear without showing what they are. Each result gets a random stage
  name, and you pick the better of two at a time; a merge sort keeps it to about
  n·log2(n) matches, and sides are shuffled each match. Keys: `A` / `L` play the
  left / right clip, `Space` plays both, `←` / `→` pick a winner, `↓` calls it
  too close, `U` undoes, `Esc` leaves. The reveal shows the ranking with real
  names, and the session is saved in `listening/` (ignored).
- **Leaderboard:** the trophy icon replays every saved head-to-head into Elo
  ratings (start 1500, K 32, ties count half) with wins, losses, ties and win
  rate. A voice is a model plus its sound-changing settings, so the same voice
  accumulates across texts and sessions; ratings with fewer than five matches
  are marked provisional. Sessions can be deleted one by one or all at once.
- **Timing:** each card shows one number, how long the whole run took. It
  includes starting the process and loading the model, so it is a feel for
  speed, not a measurement.

Text, selections and settings persist in the browser. Icons show their label
on hover or focus.

## Benchmark

Pick texts from the fixed suite (`read-aloud-v1`: a short sentence, a
paragraph, a long passage), models, a runner, and a repeat count. Each model
runs at its default settings; a warm-up run per model and text is discarded
unless unticked. Samples keep no audio.

- **Cold** runs each sample as a fresh CLI process, so every sample pays
  process start and model load. All FluidAudio models can run cold.
- **Warm** sends samples to the helper, which loads a model once per model and
  text (reported as Load, even when the load falls on the warm-up) and reuses
  it, as uttr does. Synth is then what a read in uttr costs, and Memory is the
  helper's footprint while synthesizing. Warm covers Kokoro, Supertonic-3 and
  Chatterbox Nano.

The table has one row per model and text, sortable by any column, with the
median and, below it, the range across samples. Memory is the highest peak
across samples. The info button explains each column.

A finished run is saved as a report in `reports/` (ignored), recording the
suite, procedure, every sample, and the Mac: model, chip, memory, macOS, and
the FluidAudio version `setup.sh` built. Reports can be reopened, downloaded as
JSON for other tools, or deleted from the Reports panel. Cancelled runs aren't
saved.

How the numbers are produced:

- Release builds of the CLI send their timing logs to the macOS unified log,
  so the server always passes `--metrics` and reads the JSON it writes.
- In cold runs, **Load** is paid every sample and a fresh process's first
  inference can include one-time setup; prefer warm runs for Synth.
- For Kokoro and PocketTTS, `--metrics` also transcribes the output with
  Parakeet to report WER; that adds to Wall and Memory but not to Load or Synth.
- **Memory** is the CLI process's peak resident memory, read when it exits.
  Memory the Neural Engine holds may not be fully counted.
- PocketTTS small reports no timings. The CLI writes whole files, so
  PocketTTS's streaming time to first audio does not show.

Listen and Benchmark never run at the same time: the server runs one
synthesis at a time, and overlapping work would distort timings.

## Latency

Needs the warm helper. Pick a text (a suite text or your own), chunking
strategies, models, playback speeds and repeats. For each model the helper
loads once, warms up on a discarded run, then synthesizes the text with every
strategy, chunk by chunk, keeping the stitched audio of the last repeat.

Strategies split text with a copy of uttr's own rule (`SpeechChunks.split`:
NLTokenizer sentences, words past a cap) plus two knobs: a different cap, and
shorter leading chunks cut at a clause (`, ; : – —`) where one fits within the
limit, else at a word. Presets: uttr today, short first chunks of 40, 60 and 80
characters, a 60 → 120 ramp, a 150 cap, and the whole text.

Each run's chunk timings are replayed through uttr's `SpeechPipeline`: one
chunk synthesizing at a time, chunk k starting only once playback reaches
chunk k − 2, and a chunk playing once it's synthesized and the previous one
has finished. That gives first audio (the first chunk's synthesis), stalls,
the longest stall and total stall time at each speed; the table shows medians
across repeats, with the fastest first audio highlighted. Each strategy's
stitched audio plays from its row, so seams can be heard, and "Timeline and
chunks" draws a typical run's synthesis and playback lanes with stalls in red,
plus every chunk's text and timings.

The crossed-swords icon on a model's results runs a blind head-to-head on
the strategies' stitched audio, so seams are judged without knowing which
strategy made them. Those sessions feed a separate Chunking leaderboard (the
trophy icon here, or the Chunking tab of the leaderboard), apart from voices.

What the replay leaves out: reading the selection, which uttr does first;
synthesis competing with playback for the CPU; and the FluidAudio version,
which is the workbench's (0.18.5), not uttr's (0.14.3). Chatterbox Turbo and
the other MLX voices aren't covered.

## Model storage

Nothing downloads until a model's first run, so that run takes longer.

**mlx-audio:** uv builds the Python environment (`mlx-audio==0.6.9` on Python
3.12) on first use and keeps it in uv's cache; `uv cache clean mlx-audio`
removes it. Model weights download through Hugging Face into its cache,
`~/.cache/huggingface/hub` unless `HF_HOME` or `HF_HUB_CACHE` says otherwise.
They are separate from the copies uttr downloads into its own Voice Models
folder. Listen's **Downloaded voices** panel shows each voice's size there and
deletes it; it touches only the folders of the repos listed in the catalog, and
codec repos a voice pulls in alongside stay until removed with the Hugging Face
CLI.

**FluidAudio** keeps TTS models in `~/.cache/fluidaudio/Models/` and ASR models
(Parakeet, used for WER) in `~/Library/Application Support/FluidAudio/Models/`.
They stay until deleted. uttr isn't sandboxed and uses FluidAudio's defaults
for Kokoro and Parakeet, so it shares those folders. Note that FluidAudio
0.18.5 replaces cached Kokoro bundles that lack newer shape metadata, so
running Kokoro here can update the files uttr loads.

Models needing a reference recording (StyleTTS2, LuxTTS) and Inflect are left
out. Outputs, the command and the log for each run are kept under `runs/`
(ignored).
