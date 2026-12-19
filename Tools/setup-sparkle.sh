#!/bin/bash
# Run interactively on the maintainer's Mac. Never send the exported key to stdout.
set -euo pipefail
umask 077
tools=${1:?Pass the Sparkle bin directory from the resolved Swift package}
repo=ShishirAravindan/uttr
account=io.github.Rakk301.uttr
[[ -x "$tools/generate_keys" && -t 0 ]] || { echo "Run in Terminal with the Sparkle bin directory." >&2; exit 1; }
[[ $(gh api user --jq .login) == ShishirAravindan ]] || { echo "Expected the uttr repository owner." >&2; exit 1; }
names=$(gh secret list -R "$repo" --json name --jq '.[].name')
if grep -qx SPARKLE_PRIVATE_KEY <<< "$names"; then
    echo "SPARKLE_PRIVATE_KEY already exists. Refusing to replace it." >&2
    exit 1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$tools/generate_keys" --account "$account"
"$tools/generate_keys" --account "$account" -x "$work/uttr-sparkle.key"
echo "Save the following file as a secure attachment in your password manager."
echo "$work/uttr-sparkle.key"
echo "Use Command-Shift-G in the file picker to enter its path. Keep this window open."
read -r -p "After checking your backup, type upload to set the GitHub Actions secret: " answer
[[ "$answer" == upload ]] || exit 1
gh secret set SPARKLE_PRIVATE_KEY -R "$repo" < "$work/uttr-sparkle.key"
echo "Saved the Actions secret. The original key remains in your login keychain."
