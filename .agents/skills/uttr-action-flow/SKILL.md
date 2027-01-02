---
name: uttr-action-flow
description: Change what happens between a uttr shortcut and its result, including dictation, instruct (⌥C), read aloud (⌥R), action priority, cancellation, selection reading, paste delivery, or menu-bar state. Not for model loading or UI-only styling.
---

# Action flow in uttr

Read the Action Coordination section of [architecture](../../../docs/architecture.md)
for the priority table, then trace the change through these owners:

| Concern | Owner |
|---|---|
| What a request does to the current action | `Swift/Coordination/ActionPolicy.swift` |
| Foreground state, runs, cancellation, delivery checks | `Swift/Coordination/ActionCoordinator.swift` |
| Icon and sounds for each state | `Swift/Coordination/MenuBarFeedback.swift` |
| Capture, selection copy, paste events | `AudioRecorder`, `SelectionReader`, `PasteManager` |
| Connecting real components to `ActionServices` | `setupCoordinator()` in `Swift/uttr.swift` |

## Rules to keep

- **Policy decides, the coordinator acts.** Put priority rules in `ActionPolicy`.
  The coordinator adds checks that need more than the foreground state, such as
  a dictation still cleaning up in the background.
- **Work belongs to a run.** Start it with `newRun`. After every `await`, check
  `isActive(run)` before changing state, saving history, or delivering. End it
  through `conclude`.
- **Foreground is not the only work.** A new recording can start while an earlier
  one transcribes or pastes. Use `setStage` so a background run never takes over
  the foreground state. Updates wait for `onIdleChanged`, which covers both.
- **Refuse before stopping.** Check model readiness and permissions before
  `preempt()`, so a refused request leaves the current action alone.
- **Cancelled is not finished.** A cancelled selection read may still be restoring
  the clipboard. `drainCancelled()` makes the next read wait for it.
- **Snapshot choices early.** The cleanup model and prompt are fixed when capture or
  instruct starts, and the voice when ⌥R is pressed. Whether to tidy a dictation is
  read after transcription.
- **Feedback follows state.** Derive the icon from `phase`; features do not set it.

## Delivery

The target app is recorded when dictation capture stops, or when ⌥C is pressed.
Focus is checked again immediately before pasting, after any Quick Controls
handoff. If it changed, the text stays on the clipboard.

`PasteManager` reports that key events were posted, not that the target app
inserted the text. It restores the clipboard 0.5 s later, unless something newer
was copied. Do not describe a successful callback as confirmed insertion.

History is queued before the paste so a failed insertion can be recovered. On quit,
a transcript being cleaned is saved as it was. Keep both when reordering steps.

## Interleavings to review

- A second press during each state, especially recording over transcribing or cleaning
- Focus changing, or Quick Controls closing, just before a copy or paste
- Capture failing to start, failing to stop, or losing its device
- A late completion arriving after cancellation, replacement, or quit

If a guarantee changes, describe the behavior before and after, and update the
table in the architecture doc with it. Device handling, storage, and clipboard
fidelity are separate changes unless the task includes them.

For provider, voice, or cleanup backend lifetimes, use
[uttr-model-lifecycle](../uttr-model-lifecycle/SKILL.md). To test the change, use
[uttr-validation](../uttr-validation/SKILL.md); most of it belongs in the
`coordination` test.
