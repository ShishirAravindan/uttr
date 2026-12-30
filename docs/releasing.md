# Releasing Guide

Releases are built by [release.yml](../.github/workflows/release.yml).
The app lives in [ShishirAravindan/uttr](https://github.com/ShishirAravindan/uttr);
the Homebrew cask lives in the separate
[ShishirAravindan/homebrew-tap](https://github.com/ShishirAravindan/homebrew-tap).

## Rehearsing a release

For changes to the workflow, build script, signing or packaging, the owner can
rehearse on a trusted branch in this repository. Review the complete commit,
including workflows, tests, scripts and dependencies, before signing it.
Branch workflows run their own code. The SHA check prevents accidentally
signing a different revision. It cannot protect secrets from someone who
can push a modified workflow. Keep repository write access restricted.

From the reviewed branch after pushing it, run

```bash
gh workflow run release.yml --repo ShishirAravindan/uttr \
  --ref "$(git branch --show-current)" -F dry_run=true -f reviewed_sha="$(git rev-parse HEAD)"
```

The original actor and anyone retrying a rehearsal must be the repository
owner. A moved branch fails the SHA check. Review the new revision before
dispatching again. Never sign unreviewed fork code.

The workflow must already exist on the default branch with manual dispatch
enabled. Since Release already meets that condition, the CLI can dispatch a
branch with new inputs before the default branch's web form exposes them.
For a new workflow, land the dispatch entry point on main first.

The read-only build job runs tests, signs version `0.0.0` and verifies the
packaged app. It ignores bump, version and title. Each rehearsal has independent
concurrency and consumes a workflow run number. It never reserves a version,
pushes a tag, publishes a release or feed, or accesses the tap token.

Download the three-day `rehearsal-<commit>-<attempt>` artifact into an empty
directory. From the repository root, substitute the run ID, exact artifact
name and workflow run number shown in Actions. Use the exact artifact name
so the CLI extracts the ZIP and checksum directly into the chosen directory.

```bash
out=$(mktemp -d)
gh run download RUN_ID -R ShishirAravindan/uttr -n ARTIFACT_NAME -D "$out"
(cd "$out" && shasum -a 256 -c uttr.zip.sha256)
Tools/verify-release.sh "$out/uttr.zip" 0.0.0 BUILD_NUMBER
```

Compare the checksum with the run summary. Rehearsals use the real bundle ID
and signing identity. Installing or launching one can affect your regular app
and data. Use a disposable account for live checks.

## Cutting a Release

During review, apply exactly one release label to the PR that should ship
the accumulated changes. Create these labels once in GitHub → Issues → Labels
if they are missing. Only maintainers should apply them.

| Label | On merge into main |
|---|---|
| None | No publication |
| `release:patch` | Increment the patch number |
| `release:minor` | Increment the minor number and reset patch |
| `release:major` | Increment the major number and reset minor and patch |

The read-only Release labels workflow checks PRs on open, reopen, new commits
and label changes. It has no signing or publishing steps. Fix conflicting or
unknown release labels before merging.

Use a merge commit. On a push to main, Release looks up the merged PR for
the exact pushed commit and replays its label changes up to the merge event.
Adding or removing a label after merge has no effect. A single-parent push,
including a squash or rebase, skips publication. Only the tip of a push is
evaluated. A missing or ambiguous PR association or incomplete merge history
stops the workflow before signing. Check the PR and retry the failed job if
GitHub was still recording the merge.

The merged PR supplies the release title. GitHub notes include PRs merged
since the last published tag, even if they had no release label. The updater
gets a shorter summary. Both use the same opening list of changes. The list
omits internal work such as `fix(ci)` and `feat(build)`. When there are no
user-facing titles it says “Maintenance improvements.” Use the manual
`changes` input to supply a more specific summary.

### Manual fallback

For a missed release or an exact version, run the Release workflow from
[Actions](https://github.com/ShishirAravindan/uttr/actions/workflows/release.yml)
→ **Run workflow** on `main`, or from a terminal:

```bash
gh workflow run release.yml --repo ShishirAravindan/uttr -f bump=minor
```

| Input | Use |
|---|---|
| `dry_run` | Leave false to publish. Enable for a [rehearsal](#rehearsing-a-release). |
| `reviewed_sha` | Leave empty to publish. Required full commit ID for rehearsals. |
| `bump` | `patch` (default), `minor`, or `major`, applied to the latest `vX.Y.Z` tag |
| `version` | An exact `X.Y.Z` instead of the bump. It must be newer than the latest tag. |
| `changes` | Optional plain-text summary shared by GitHub and Sparkle, one change per line. |
| `title` | Release title. Defaults to the last merge PR title through the selected commit. Prefixes are stripped from automatic and typed titles. |

Use a patch for fixes, a minor version for new features, and a major version for
breaking changes to settings or stored data. Publication is blocked from any
other branch and for a version whose tag already exists.

## Automated Pipeline

1. **Version:** choose the next version from the inputs.
2. **Test:** the macOS 26 runner selects Xcode 26.4.1 and runs `Tools/test.sh`. A
   failing test stops the release before anything is built or tagged.
3. **Build:** import the [release certificate](#release-signing) into a temporary
   keychain. `Tools/build.sh -c Release` builds into a temporary derived-data
   directory, stamping the version as `MARKETING_VERSION` and the workflow run
   number as `CURRENT_PROJECT_VERSION`, then signs the app with the certificate.
   Its Verify phase checks the stamped version, build number, bundle ID,
   architecture and signature.
4. **Package:** use ditto to create `uttr.zip`. [Verify the extracted app](../Tools/verify-release.sh)
   against the stable v0.7.0 signing requirement, version and build number.
   Retain the ZIP, SHA256 and signed feed for three days as `release-<commit>-<attempt>`.
   A deliberate certificate rotation requires reviewing the pinned requirement.
5. **Tag:** the separate Ubuntu publish job downloads the package, checks its
   SHA256 against the build output, names the release `uttr vX.Y.Z: <title>`
   and pushes the `vX.Y.Z` tag at the selected commit.
6. **Publish:** create a [GitHub Release](https://github.com/ShishirAravindan/uttr/releases)
   with the release name, ZIP, appcast, installation instructions and hash.
7. **Update the tap:** check out `ShishirAravindan/homebrew-tap`, update
   `Casks/uttr.rb` with the version/hash, and open a `bump/uttr-v…` PR there,
   titled with the release name.

Production requests queue in one concurrency group. GitHub may start them in
a different order from the merges. A duplicate or stale request fails before
signing if a later release already contains it. Check the latest release before
dispatching manually. A tag ahead of the published version stops the queue's
next release until the [partial release is repaired](#recovering-an-interrupted-release).
`Tools/build.sh` stamps local builds with the latest `vX.Y.Z` tag, unless
`--version` or `UTTR_VERSION` is set; builds started from Xcode keep the
project's placeholder version. There is no required `CHANGELOG.md`
in this repository.

## Release Signing

Releases are signed with a self-signed certificate so upgrades keep their
Accessibility and Microphone grants. macOS stores each grant with the app's
designated requirement. For a signed release that is the bundle ID plus the
certificate, the same for every release. An unsigned build's requirement is its
content hash, which changes with every build. Verify fails if a signed build's
requirement still names a content hash. Developer ID with notarization would
also remove the first-launch Gatekeeper step, but costs $99 a year.

App signing uses two repository secrets:

| Secret | Contents |
|---|---|
| `RELEASE_SIGNING_P12` | The certificate and private key as a base64-encoded `.p12` |
| `RELEASE_SIGNING_PASSWORD` | The `.p12` password |

The certificate is **uttr Release Signing**, RSA 4096, valid until December 2036.
The maintainer keeps the `.p12` and its password outside GitHub. Replacing the
certificate changes the designated requirement, so every user must grant access
again after the next upgrade. To restore it, set both secrets again from that copy:

```bash
base64 -i uttr-release-signing.p12 | gh secret set RELEASE_SIGNING_P12 --repo ShishirAravindan/uttr
gh secret set RELEASE_SIGNING_PASSWORD --repo ShishirAravindan/uttr
```

To create a certificate, open `/System/Library/CoreServices/Certificate Assistant.app`
and choose **Create a Certificate…**: Identity Type **Self-Signed Root**,
Certificate Type **Code Signing**, and **Let me override defaults** to set the
validity period and key size. Keep the default key usage (Signature) and extended
key usage (Code Signing). Then, in
`/System/Library/CoreServices/Applications/Keychain Access.app`, select the
certificate under **My Certificates** and choose **File → Export Items…** as a
`.p12`.

## Sparkle update signing

The macOS certificate signs the app and its helpers. A separate Ed25519 key
signs the final ZIP. Every configured Release embeds the public half. Sparkle
reads the signature and version from the [latest appcast](https://github.com/ShishirAravindan/uttr/releases/latest/download/appcast.xml).
The ZIP URL names an exact tag, so a later release cannot change that download.

### One-time setup

1. Resolve packages with `Tools/build.sh -c Release --derived-data "$dir"`
   where `dir` is a temporary directory. Run the following in Terminal on
   the maintainer's Mac, signed into the owner account through `gh`.

   ```bash
   umask 077
   keys="$dir/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys"
   "$keys" --account io.github.Rakk301.uttr
   backup="$(mktemp -d)/uttr-sparkle.key"
   "$keys" --account io.github.Rakk301.uttr -x "$backup"
   echo "$backup"
   ```

2. Approve the Keychain prompts and store the exported file as an encrypted
   attachment in a password manager. Verify you can retrieve it. Keep the
   Keychain original. Never paste the key into chat or a tracked file.
3. Check the repository Actions secrets first. Only if the secret
   is missing, use the command below. Delete the temporary export afterwards.

To recover a lost GitHub secret, restore the **same** key with
`gh secret set SPARKLE_PRIVATE_KEY -R ShishirAravindan/uttr < "$backup"`.
To restore an empty Keychain account, use Sparkle's `generate_keys --account
io.github.Rakk301.uttr -f "$backup"`. If all copies are lost, pause releases
and plan a recovery or manual reinstall. Generating an unrelated key can break
the update path. The workflow checks continuity against the previous app
after the initial transition from v0.7.0.

### Publication

The optional `changes` dispatch input takes plain text, one change per line.
The first update-enabled release defaults to an explanation of the updater.
Later releases use changes from first-parent titles since the last published
tag. Review those titles and override the summary when needed.
The feed embeds escaped list items. GitHub adds installation instructions
and a checksum to the same summary.

Rehearsals create a disposable key and verify the feed against the rehearsal
ZIP. They cannot validate the production secret. The workflow checks for a
higher build number than the latest published app and stages both files in
a draft before publishing. After release, check that the latest feed resolves
to the new build and the tagged ZIP. Keep the first cask update available to
users of older versions before enabling Homebrew's `auto_updates true`.

## Maintainer Review

Before merging an app change, review its PR build and the manual checks relevant
to the changed behavior. Merge with **Create a merge commit** so the PR's commits
land on `main` as written. After running a release:

- Inspect the Release run in [Actions](https://github.com/ShishirAravindan/uttr/actions).
- Verify the published ZIP, tag, SHA256, and the version in Settings → General → About.
- Review and merge the generated cask PR in the tap. Publishing the app release
  does not itself make the Homebrew update available.

Only the publish job's `GITHUB_TOKEN` has `contents: write` for tags and releases
and `pull-requests: read` for generated notes. The separate
`HOMEBREW_TAP_TOKEN` secret is used to check out the tap and open its cask PR.

## Recovering an interrupted release

Check the run summary, the [tags](https://github.com/ShishirAravindan/uttr/tags),
the release (including drafts) and the tap PRs before retrying.

- **No tag pushed.** Fix the failure and retry the reviewed commit if unchanged.
  For a code fix, review the new commit before dispatch. Recheck the next version.
- **Tag exists, release missing or incomplete.** Do not rerun the entire release.
  Verify the remote tag points to the run's commit. Download its exact
  `release-<commit>-<attempt>` artifact. Verify the ZIP as above using the tagged
  version without the v, the original run number and the summary hash.
  Finish the draft or create the release against the existing tag with that ZIP and matching appcast,
  original title, installation notes and SHA256. Stop if the artifact expired
  or any check disagrees. Never move the tag or substitute a rehearsal.
- **Release published, tap missing.** Download the published ZIP, verify its
  hash and update or open the tap PR with the same version and SHA256. Review
  and merge that PR without publishing another app version.

Users install or upgrade through:

```bash
brew tap ShishirAravindan/tap
brew install --cask uttr
# After the cask update is merged:
brew update
brew upgrade --cask uttr
```

## Local Packaging

Build an unsigned Release into a derived-data directory of your choice. The app
lands under its `Build/Products/Release/`, and Verify checks the stamped version.
To sign it as a release is signed, import the `.p12` into a temporary keychain
as the Import signing certificate step in
[release.yml](../.github/workflows/release.yml) does. Then pass the identity
with `--sign-identity` and that keychain with `--sign-keychain`. A certificate
in the login keychain also works, but macOS asks for your login password before
each use:

```bash
Tools/build.sh -c Release --derived-data /path/to/derived-data
cd /path/to/derived-data/Build/Products/Release
zip -r /tmp/uttr.zip uttr.app
shasum -a 256 /tmp/uttr.zip
```

To install a local Release build, run `Tools/build.sh -c Release --install`; only
`--install` replaces `/Applications/uttr.app`.
Local packaging does not publish a release or update the tap. The distributed
app is self-signed and not notarized; follow
[Getting Started](getting-started.md#allowing-the-app-gatekeeper) for first-launch
Gatekeeper handling.

## Troubleshooting

- **Tests fail:** the Run tests step names the failing test; run `Tools/test.sh <name>` locally.
- **Build fails:** the Build App step shows the failing phase (Resolve packages, Build, Sign or Verify) and its errors.
- **Certificate import fails:** check that both signing secrets are set and that
  the password matches the `.p12`.
- **Tag collision:** inspect remote tags before retrying; the workflow refuses to
  overwrite an existing tag.
- **Tap update fails:** check `HOMEBREW_TAP_TOKEN` access and whether a release
  already exists, then repair the cask update in the tap repository.
- **Homebrew still shows the old version:** confirm the cask PR was merged, then
  run `brew update` before upgrading.
