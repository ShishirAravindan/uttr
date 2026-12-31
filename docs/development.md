# Development Guide

This guide covers building and developing uttr from source.

## Prerequisites

- **Xcode 26.4 or later** — CI builds with 26.4.1
- **macOS 15.5 or later** — Required to run the app
- **Apple Silicon** — Required for FluidAudio / Neural Engine
- **Network access** — For package resolution, and for the app's first model download

### Third-party packages

uttr depends directly on six Swift packages:
[FluidAudio](https://github.com/FluidInference/FluidAudio),
[MLX Swift](https://github.com/ml-explore/mlx-swift),
[MLX Audio Swift](https://github.com/Blaizzy/mlx-audio-swift),
[Sparkle](https://github.com/sparkle-project/Sparkle),
[Swift Hugging Face](https://github.com/huggingface/swift-huggingface), and
[Yams](https://github.com/jpsim/Yams).

- **Resolution:** Xcode fetches them, and the packages they depend on, through
  Swift Package Manager. The checked-in `Package.resolved` pins every version.
- **Acknowledgements:** Settings → General → About → Acknowledgements credits these six
  with their makers and licenses. When a direct dependency is added or removed,
  update the list in `Swift/AcknowledgementsView.swift`.

## Repository Structure

```
uttr/
├── Swift/                          # macOS app source
│   ├── uttr.swift                  # App entry point
│   ├── AudioRecorder.swift         # Audio capture
│   ├── HotkeyManager.swift         # Global hotkeys
│   ├── Transcription/              # Provider protocol + implementations
│   └── ...
├── iOS/                            # iPhone app and keyboard, a proof of concept (docs/ios.md)
├── docs/                           # Documentation
├── Tests/                          # Standalone tests
├── Tools/                          # build.sh and test.sh
├── .github/workflows/              # PR build and release automation
├── uttr.xcodeproj/                 # Xcode project
└── README.md
```

## Building the App

### 1. Clone the Repository

```bash
git clone https://github.com/ShishirAravindan/uttr.git
cd uttr
```

### 2. Open in Xcode

```bash
open uttr.xcodeproj
```

### 3. Build and Run

- Select the **uttr** scheme
- Press `Cmd+R` to build and run
- Grant permissions when prompted

Or use the build script, which builds Debug by default:

```bash
Tools/build.sh
```

It prints one line per phase (Resolve packages, Build, Verify, and Install with
`--install`) and writes the full `xcodebuild` output to `uttr-build.log` in the
DerivedData folder. On failure it shows the error lines and the log's path.

| Option | Use |
|---|---|
| `-c Release` | Build Release. The app stays in DerivedData |
| `--install` | With `-c Release`, replace `/Applications/uttr.app` after Verify passes |
| `--open` | Open the built app: the installed copy with `--install`, otherwise the DerivedData copy |
| `--clean` | Clean the build folder first |
| `-v`, `--verbose` | Stream the full `xcodebuild` output |
| `--derived-data DIR` | DerivedData folder (`UTTR_DERIVED_DATA`). Default: Xcode's own |
| `--version X.Y.Z` | Version to stamp (`UTTR_VERSION`). Default: the latest `vX.Y.Z` tag |
| `--build-number N` | Build number to stamp (`UTTR_BUILD_NUMBER`). Default: the project's |
| `--sign-identity NAME` | With `-c Release`, sign with this certificate (`UTTR_SIGN_IDENTITY`). Default: unsigned |
| `--sign-keychain PATH` | Keychain holding that certificate (`UTTR_SIGN_KEYCHAIN`) |

A flag beats its environment variable. Verify checks the built app's version,
build number (when set), bundle ID, and that it is `arm64`. For a signed Release,
it also checks the signature and that the designated requirement names the bundle
ID and certificate. With `GITHUB_ACTIONS`
set, the output is verbose and uncoloured.

### Debug and Release identity

Debug builds produce **uttr Debug.app** with an amber DEV badge on the comma-eyed u icon
(D at smaller sizes). A D beside the menu bar icon and the badged icon in About identify
the running build. `Tools/build.sh --open` opens it from the build directory.
`Tools/build.sh` stamps both configurations with the latest `vX.Y.Z` tag, unless
`--version` or `UTTR_VERSION` is set, so Settings → General → About shows the version the
build is based on; a build started from Xcode shows the project's placeholder
version.

Debug uses Xcode's automatic signing with an Apple Development certificate for the
project's team, covering the complete app bundle and its Info.plist. macOS ties
its grants to the bundle ID and that certificate, so they survive rebuilds. To
build Debug under your own account, select your team under Signing & Capabilities
in Xcode. Xcode builds Release unsigned; only a certificate
named with `--sign-identity` signs it, as the release workflow does. See
[Release signing](releasing.md#release-signing).

Release builds use **uttr.app** and the icon without the badge. The existing bundle
IDs stay `io.github.Rakk301.uttr.debug` and `io.github.Rakk301.uttr`, so macOS keeps
their permission grants separate. Settings and transcription history are shared;
logs follow the app's bundle name under `~/Library/Logs/`.

Both icons are checked in as static PNGs in `Assets.xcassets/AppIcon.appiconset`
and `Assets.xcassets/AppIconDebug.appiconset`. Update the corresponding asset set
when changing either icon.

## Required Permissions

When running from Xcode, you'll need to grant:

| Permission | Purpose | How to Grant |
|------------|---------|--------------|
| Microphone | Audio recording | Prompt appears, or System Settings → Privacy |
| Accessibility | Global hotkeys, paste | System Settings → Privacy → Accessibility |

Enable **uttr Debug** separately from **uttr**. The Accessibility action opens
System Settings even on repeated requests. If the app is missing from the list,
use the folder action beside the guidance to select the running app in Finder,
then add that app with **+** in System Settings. This works for Xcode, script,
and temporary build locations; it does not assume the app is in `/Applications`.

Ad-hoc signatures identify a particular build, so macOS may require a fresh grant
after rebuilding. For permission continuity across builds, use your own Apple
Development certificate/team in Xcode. Grant the app's permission; granting Xcode
does not replace the app's own approval.

## Debugging

### Swift Logs

Logs appear in Xcode console. Filter by component:

- `[AudioRecorder]` — Recording issues
- `[HotkeyManager]` — Hotkey registration
- `[FluidAudioProvider]` — Transcription issues

### Common Issues

**Hotkey not working:**

- Verify Accessibility permission is granted
- Check another app isn't using the same hotkey

**Transcription fails on first run:**

- The Parakeet model (~600 MB) downloads during provider preparation on launch — wait for completion
- Check network connectivity if download stalls

File logs are under `~/Library/Logs/uttr/` for Release and
`~/Library/Logs/uttr Debug/` for Debug. See [Troubleshooting](troubleshooting.md).

## Tests

The tests use temporary files and do not launch the app or touch your history.
The local cleanup test uses a temporary loopback HTTP server. The tests need
only the Swift compiler and macOS SDK:

```bash
Tools/test.sh                 # all tests
Tools/test.sh --list          # their names
Tools/test.sh speech          # one test
```

Each test reports PASS or FAIL; the rest still run after a failure, and the
script exits non-zero if any failed. CI runs the same script. To add a test, add
its sources to the list in `Tools/test.sh`.

To run the tests before every push, turn on the repository's hooks once per
clone. This replaces any hooks in `.git/hooks`:

```bash
git config core.hooksPath .githooks
```

The pre-push hook tests your working tree and skips pushes that only delete
branches or push tags. `git push --no-verify` skips it.

The clipboard test uses a private named pasteboard, never the general one. The
selection and speech tests use fake voices: they never post Cmd+C, read the
clipboard, or play audio. The coordination test drives the action coordinator with
fake capture, models, selection, speech, paste, and focus. The evaluation with the
cleanup flow is described in [Cleanup](cleanup.md).

## Code Style

- One file per component/responsibility
- Use `Logger` for all logging, not `print()`
- Prefer `async/await` for asynchronous operations
- Follow existing patterns in the codebase

## Building for Distribution

```bash
Tools/build.sh -c Release --install
```

This builds, verifies, then replaces `/Applications/uttr.app`. See [Releasing Guide](releasing.md) for the full release process.

For build verification without touching an installed app or Xcode's DerivedData,
build Release into a temporary folder:

```bash
Tools/build.sh -c Release --derived-data "$(mktemp -d)"
```

The app is then under that folder's `Build/Products/Release/`.

## Architecture Diagrams

Create or edit diagrams in [Excalidraw](https://excalidraw.com). Save local working
scenes as `.excalidraw` files under `docs/assets/diagrams/`; Git ignores these
sources. Keep your working scene locally for later edits. A fresh checkout contains
the rendered images only.

Export PNGs into the same directory and reference them directly from Markdown,
for example `![uttr architecture](assets/diagrams/architecture.png)` in
`docs/architecture.md`. Use a light background, readable labels, and alt text that
describes the diagram. Update the image and its explanation together when the
implementation changes.

For local CLI rendering, the [official Excalidraw CLI](https://github.com/excalidraw/cli)
requires Node.js 22+ and an installed Chrome, Chromium, Edge, or Firefox. It renders
local scenes without an account or API key:

```bash
npx --yes @excalidraw/cli@0.2.0 render \
  docs/assets/diagrams/architecture.excalidraw \
  --out docs/assets/diagrams/architecture.png --scale 2 \
  --max-width 4096 --max-height 4096
```

Validate edits ad hoc: check scene JSON, unique element IDs, binding/container
references, and any embedded assets; render and inspect for clipping, overlapping
labels, and ambiguous arrows; then check Markdown image links and ensure sources
remain ignored. Review the diagram against current code. These checks are not
installed as repository scripts or CI jobs.

## Related Docs

- [Architecture](architecture.md) — How it works internally
- [Configuration](configuration.md) — Settings reference
- [Troubleshooting](troubleshooting.md) — Common issues
