# Configuration

uttr uses a YAML configuration file stored at:

```
~/Library/Application Support/uttr/settings.yaml
```

To open the YAML in your editor, go to Settings → Advanced → Developer and click
**Open in editor** next to `settings`. Quit uttr before editing the file, then relaunch
to load the changes. Debug and Release share this file.

**Reset uttr** in Settings → Advanced puts every value in this file back to its default,
including shortcuts and the history limit. Lowering the limit to 5 deletes older
history entries and their recordings right away, and can't be undone. Downloaded
voices, permissions, and the automatic update choice stay as they are. The other
build picks up the reset the next time it launches.

## Settings Reference

### Provider

```yaml
provider: "fluidaudio.parakeet.v3"
```

| Value | Description |
|-------|-------------|
| `fluidaudio.parakeet.v3` | Parakeet v3 — multilingual (recommended) |
| `fluidaudio.parakeet.v2` | Parakeet v2 — English only |

### Fluid Audio

```yaml
fluid_audio:
  model_version: "v3"   # v2 or v3
```

This field is retained in the serialized configuration. The provider factory uses
`provider` to select the model; `fluid_audio.model_version` does not override it.
Changing the provider in Settings updates `provider`, but does not synchronize
this field. Keep them consistent when editing YAML for clarity.

### Audio

```yaml
audio:
  input_device_uid: null   # null = follow the system default input
```

Pins recording to a specific microphone. The value is a Core Audio **device UID** — stable across reboots and replugs, unlike the numeric device ID.

Pick the device from Settings → Dictate → Microphone rather than writing the UID by hand. `null` (or omitting the `audio` block entirely) records from whatever macOS has set as the system default input.

If the pinned device isn't connected when you start a recording, uttr falls back to the system default and notes it in the log.

### Hotkey

```yaml
hotkey:
  key_code: 37           # macOS key code (37 = L)
  modifiers: ["option"]  # command, option, control, shift
```

Common key codes: `37` = L, `0` = A, `49` = Space, `36` = Return.

The read-aloud shortcut uses the same shape under its own key (default `⌥R`, key
code 15):

```yaml
read_aloud_hotkey:
  key_code: 15
  modifiers: ["option"]
cleanup_hotkey:          # clean up the selection, default ⌥C (key code 8)
  key_code: 8
  modifiers: ["option"]
```

Use the Shortcut row on the Dictate, Instruct, or Read Aloud page in Settings to
record a new hotkey — it sets these values automatically.
A shortcut needs at least one of command, option or control, and Settings rejects
one that another action already uses. If another app already holds a shortcut,
uttr logs the failure and registers the rest.

### Read-Aloud Voice

`read_aloud_voice` saves the selected voice ID. Settings without this key use
`kokoro`. Use `system` for the macOS voice or select an expressive preset in Settings.

Expressive voices download explicitly. Settings estimates the transfer for an
empty cache, including the voice's required codec and tokenizer files. Existing
files can reduce the transfer. uttr stores model files in
`~/Library/Application Support/<bundle ID>/Voice Models/`, with separate caches
for Debug and Release. The shared Chatterbox tokenizer uses the Hugging Face cache.

**Settings → Advanced → Model storage** shows how much space macOS reports for the
speech model and for each voice model folder, including its cache; a voice's status
dot says whether it is in memory. Shared downloads
outside the folder are excluded. The space reclaimed by removal depends on
whether the file system shares blocks with other files. Reveal a model in Finder
or remove it between reads. Removing the selected voice switches the choice to
System.

### Read Aloud

```yaml
read_aloud:
  playback_rate: 1.0
```

Settings → Read Aloud and Quick Controls both adjust playback speed in 0.25× steps.
The speed is saved across voices and app launches.
The default is 1× and the supported range is 0.5× to 2×. Changing the speed
during a System voice read applies to the next read.

### History

```yaml
history:
  max_entries: 5   # entries kept in history, 1 or more
```

Raising the limit keeps more entries from then on. Lowering it removes the oldest
entries, and their recordings, right away. Settings warns above 50 because each
entry keeps its recording on disk.

### Cleanup

```yaml
cleanup:
  prompt: "Fix spelling and punctuation only."   # omit to use the built-in prompt
  clean_dictation: false                          # clean dictation before pasting
```

Settings → Advanced → Instruct endpoint → Local server saves `cleanup.base_url`, the API prefix of an OpenAI-compatible server on this Mac, such as `http://127.0.0.1:1234/v1`. Press Return or leave the field to save it and reload the model list. Only `http` and `https` addresses on `localhost`, `127.0.0.1`, or `[::1]` are accepted, without a username, password, query, or fragment. An invalid address isn't saved, and an empty field removes the key.

Settings → Instruct saves the chosen local model as `cleanup.model`, or clears it when Apple Intelligence is chosen. Unrelated saves preserve both values. Settings → Instruct → Default instruction edits the prompt; Restore default removes the key. Both selection and Tidy dictation (`clean_dictation`) use the same prompt and framing; see [Cleanup](cleanup.md).

## Full Example

```yaml
provider: "fluidaudio.parakeet.v3"
fluid_audio:
  model_version: "v3"
hotkey:
  key_code: 37
  modifiers: ["option"]
audio:
  input_device_uid: null
history:
  max_entries: 5
read_aloud_hotkey:
  key_code: 15
  modifiers: ["option"]
cleanup_hotkey:
  key_code: 8
  modifiers: ["option"]
read_aloud:
  playback_rate: 1.0
```
