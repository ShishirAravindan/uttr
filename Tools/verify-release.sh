#!/bin/bash
# Check the delivered ZIP against the stable v0.7.0 identity, independently
# of the certificate imported into the build keychain.
set -euo pipefail
archive=${1:?expected ZIP}
version=${2:?expected marketing version}
build=${3:?expected build number}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ditto -x -k "$archive" "$work"
app="$work/uttr.app"
requirement='identifier "io.github.Rakk301.uttr" and certificate leaf = H"edbb8b8d1bf41c489e380a55de88abbf50231810"'
codesign --verify --deep --strict -R="$requirement" "$app"
for key in CFBundleShortVersionString CFBundleVersion; do
    expected=$version
    if [[ $key == CFBundleVersion ]]; then expected=$build; fi
    actual=$(plutil -extract "$key" raw "$app/Contents/Info.plist")
    if [[ $actual != "$expected" ]]; then
        echo "error: $key is $actual, expected $expected" >&2
        exit 1
    fi
done
