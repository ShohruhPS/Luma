#!/bin/bash
# Publish the generated feed with this exact DMG in the same GitHub release.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SPARKLE_DIR:?Point SPARKLE_DIR at the official Sparkle 2.11.2 distribution}"
dir="${1:?Pass the absolute path to the release directory}"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
bundle=$(plutil -extract CFBundleIdentifier raw Info.plist)
archive="$dir/Luma-$version.dmg"
test -s "$archive"
# Isolate this version from other release assets. Generate the feed and both
# signatures in one invocation so signing requires just one Keychain lookup.
stage=$(mktemp -d "$dir/feed.XXXXXX")
trap 'rm -rf "$stage"' EXIT
cp "$archive" "$stage/"
"$SPARKLE_DIR/bin/generate_appcast" --account "$bundle.updates" --maximum-deltas 0 \
  --download-url-prefix "https://github.com/ShohruhPS/Luma/releases/download/v$version/" "$stage"
grep -q 'sparkle:edSignature=' "$stage/appcast.xml"
grep -q "<sparkle:bundleIdentifier>$bundle</sparkle:bundleIdentifier>" "$stage/appcast.xml"
mv "$stage/appcast.xml" "$dir/appcast.xml"
