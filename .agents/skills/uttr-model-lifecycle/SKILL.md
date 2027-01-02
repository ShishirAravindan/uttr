---
name: uttr-model-lifecycle
description: Add, switch, download, load, or unload a uttr model, including Parakeet transcription, read-aloud voices, and Apple or local-server cleanup. Use for changes to provider protocols, model status, retries, storage, or teardown.
---

# Model lifecycle in uttr

Transcription, voices, and cleanup each manage their models differently. Identify
which one the change touches before applying a pattern from another.

## Transcription

`AppDelegate` in `Swift/uttr.swift` owns the provider. `TranscriptionProviderFactory`
maps the saved ID to a `FluidAudioProvider`.

- `speechModelLoad` goes up whenever a load starts or is abandoned. Progress,
  success, and failure must compare their captured value before reporting.
- `SpeechModelStatus` is the one source for Settings, retry, and whether recording
  is allowed. Ready and failed ignore late progress.
- A switch tears down the old provider, then replaces it, in a task nobody retains.
  Nothing waits for a transcription in progress or serializes two quick switches.
  The load counter stops stale reports; it does not make the handoff safe.
- A failed load is retried by the next recording shortcut or Retry in Settings.

## Voices

`ReadAloudVoices` selects and prepares voices, and `ReadAloud` owns playback.

- `ReadAloud.useEngine` keeps the current voice until its read ends, then tears
  the old one down.
- `TTSModelHost` holds one expressive model and serializes loading, synthesis, and
  unloading. It unloads after five idle minutes.
- `SharedVoicePreparation` outlives a read that stops waiting for it. Cancelling
  a read must not cancel a preparation that another read can use.
- Pressing ⌥R never starts an expressive download; those are explicit in Settings.
  Kokoro does download on first use. A voice that cannot load falls back to System.
- Removal checks that no read started while it waited to unload the model.

## Cleanup

`TextCleanup` runs one generation at a time for both dictation and selections. Read
[Cleanup](../../../docs/cleanup.md) for the full contract.

- A cancelled generation stays owned until its backend finishes; new requests
  return busy.
- `LocalCleanupError` is thrown, and the dictation is saved without pasting. Other
  failures return the original text. A new backend must choose between these.
- Local requests stay on loopback, without proxies or redirects.

## Interleavings to review

- Switching or retrying during a download, a load, or active use
- Cancelling the caller while the model work continues
- A late result arriving after its model was replaced
- Quit: `cleanup()` in `AppDelegate` starts teardown tasks and does not await them

Update [Configuration](../../../docs/configuration.md) when a saved ID, default, or
storage location changes. For a package change, also follow the third-party
packages section of [Development](../../../docs/development.md).

For how a run uses the model, use
[uttr-action-flow](../uttr-action-flow/SKILL.md). To test the change, use
[uttr-validation](../uttr-validation/SKILL.md).
