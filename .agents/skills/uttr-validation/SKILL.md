---
name: uttr-validation
description: Choose, run, or add checks for a uttr change, and report what they prove. Use when picking standalone tests, writing an interleaving test, verifying a build, or working without a Mac.
---

# Validation in uttr

[Development](../../../docs/development.md) has the build options and test setup.
This skill covers which checks to use.

## Choose the tests

Run the affected tests while iterating, for example
`Tools/test.sh coordination speech`. Run `Tools/test.sh` once before handing off.

| Changed area | Tests |
|---|---|
| `Swift/Coordination/` | `coordination` |
| `Swift/Cleanup/` | `cleanup`, `local-cleanup`, `coordination` |
| `Swift/Selection/`, `ClipboardTransaction.swift` | `selection`, `clipboard`, `speech` |
| `Swift/Speech/` | `speech`, `speech-pipeline`, `expressive-speech`, `coordination` |
| `SpeechModelStatus.swift`, `DirectorySize.swift` | `speech-model`, `expressive-speech` |
| `HistoryManager.swift` | `history`, `speech`, `quick-controls` |
| `QuickControls.swift` | `quick-controls` |
| `Swift/Design/Mark*.swift` | `mark` |
| `Logger.swift` | `logger`, then all tests |
| `Tools/*.swift` | `release`, `update-feed` |

`test_sources` in `Tools/test.sh` is the authority on what each test compiles.
`uttr.swift`, `AudioRecorder`, `PasteManager`, `FluidAudioProvider`, and the
SwiftUI pages are in none of them: those changes need a build and a live check.

## Add a test

Add tests when the change warrants them, in their own commit. Extend the existing
file for that area. A new test needs an entry in both `TESTS` and `test_sources`.

- For interleavings, use `Harness` and `Gate` in `Tests/CoordinationTests.swift`.
  Hold one step open, send the overlapping request, then release the late result.
- Check what the user would notice: captures, pasted text, clipboard text, history
  entries, reported outcomes, and the final state.
- Use the fakes and temporary files. Tests must not touch the real microphone,
  models, history, logs, general clipboard, or permission grants.

## Verify the build

The tests compile selected files directly, so they miss an Xcode target that lacks
a new file. Build the configuration the change affects:

```bash
Tools/build.sh -c Release --derived-data "$(mktemp -d)"
```

`Tools/build.sh` signs Debug with the project's team. Without that certificate, build
the `uttr` scheme with `xcodebuild -configuration Debug`, a temporary
`-derivedDataPath`, and `CODE_SIGNING_ALLOWED=NO`. Pull requests build Release
only, so code inside `#if DEBUG` needs this check. Never add `--install` for
verification; it replaces the user's app.

## Without a Mac

Tests and builds need macOS, so a Linux or cloud session cannot run them. Review the
change, push the branch when authorized, and use the pull request's Tests and Build
checks. Say they ran in CI. For `project.pbxproj` edits, confirm each new file has a
file reference, a group entry, a build file, and a Sources entry.

## Report the result

Separate standalone tests, builds, and live checks, and name what was not run.
Passing tests and builds do not show that the microphone, model inference, global
shortcuts, or pasting into another app work. List the live steps that remain.
