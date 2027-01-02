# Working on uttr

## Current app

uttr is a Swift macOS menu-bar app for dictation, selection cleanup, and read
aloud. AppDelegate in `Swift/uttr.swift` creates the components, and
ActionCoordinator in `Swift/Coordination/` runs each action from shortcut to
result. Use the current source and [architecture](docs/architecture.md)
when older branches or notes disagree. Unmerged code is not shipped behavior.

Keep the registered Carbon hotkey, local inference, and existing menu-bar surface
in view when changing the product. Continuous listening, document-context access,
and additional interaction surfaces need an explicit product decision.

## Implementation and validation

- Keep device handling in AudioRecorder/AudioDeviceManager, model integration in
  the provider, and platform delivery in PasteManager. ActionCoordinator owns
  action state and runs; AppDelegate still owns transcription provider switches.
- Read the skills that match the change:
  - [uttr-action-flow](.agents/skills/uttr-action-flow/SKILL.md) for dictation,
    instruct, read aloud, cancellation, and delivery.
  - [uttr-model-lifecycle](.agents/skills/uttr-model-lifecycle/SKILL.md) for
    transcription, voice, and cleanup models.
  - [uttr-validation](.agents/skills/uttr-validation/SKILL.md) for choosing and
    adding tests, verifying builds, and working without a Mac.
- Use existing DesignTokens and native macOS controls for UI work. Preserve the
  Release identity when updating the separate Debug asset set or permission flow.
- New Swift files need Xcode project references and target membership. Preserve
  the existing Info.plist arrangement: generated keys plus `uttr-Info.plist`.
- Validate the changed behavior. Build verification should use Xcode or
  `Tools/build.sh` with a temporary `--derived-data` directory; only `--install`
  replaces `/Applications/uttr.app`. Builds do not establish live microphone,
  model inference, or paste behavior.
- The standalone tests under `Tests/` run through `Tools/test.sh`, locally and in
  CI; it holds the list of tests. There is no lifecycle XCTest
  target on main. Keep tests free of
  the user's history, logs, clipboard, audio, and permission grants unless a live
  check is explicitly intended.

## Docs and diagrams

Document the implementation that has landed. Keep settings, storage paths, app
requirements, and release instructions consistent with source and workflows.
Store rendered Excalidraw PNGs in `docs/assets/diagrams/` and reference them directly
from Markdown. `.excalidraw` scenes are local, ignored working files. Check links,
scene references, and rendered layout ad hoc; do not introduce permanent diagram
validation jobs unless requested. See [Development](docs/development.md).

## Git and review

Check status and current main before branching; preserve unrelated local changes.
Always open PRs with the authenticated `gh` CLI. Specify the origin repository
explicitly when `gh` sees both origin and upstream.
Check author/committer identity against the user's configured profile and recent
commits before committing; do not change it without authorization.

Use conventional commits: `type(optional-scope): imperative description`. One
commit does one thing. Tests get their own commits within the same PR. Changes to
agent instructions need a body explaining why the guidance is useful. Do not add
agent attribution trailers. Follow recent PRs with an italic summary, **Why** and
**Key changes**. Report validation and manual follow-up in chat instead of
adding checklists or notes to the PR author. PRs merge with a merge commit, no
squash or rebase; keep commits small and focused. Merging to main releases only with one valid
`release:patch`, `release:minor` or `release:major` label. Apply a release label
only when the user requests publication. See
[Releasing](docs/releasing.md).

`backlog.md` is ignored local planning material; keep it out of commits and PRs.
Keep shared conventions here and focused reusable workflows under `.agents/skills`.
Avoid parallel editor-specific rules or placeholder skills.
