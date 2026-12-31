#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="${1:-../Luma.app}"
cache="${SWIFT_MODULECACHE_PATH:-$TMPDIR/LumaModules}"
flags=()
mode="${2:-local}"
case "$mode" in
  test) flags=(-D DIAGNOSTICS Tests/*.swift) ;;
  public)
    : "${SPARKLE_DIR:?Set SPARKLE_DIR to the verified Sparkle 2.11.2 distribution}"
    flags=(-D PUBLIC_UPDATES -F "$SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    ;;
  local) ;;
  *) echo "Unknown build mode: $mode" >&2; exit 2 ;;
esac
if [[ "$mode" != public && -e "$out/Contents/Frameworks/Sparkle.framework" ]]; then
  echo "Build into a clean destination to avoid mixing public and local versions." >&2
  exit 1
fi
mkdir -p "$out/Contents/"{MacOS,Resources,Frameworks} "$cache"
swiftc -swift-version 5 -O -whole-module-optimization -warnings-as-errors \
  -target arm64-apple-macosx15.0 -module-cache-path "$cache" -parse-as-library \
  Sources/*.swift ${flags[@]+"${flags[@]}"} -o "$out/Contents/MacOS/Luma"
cp Info.plist "$out/Contents/"
cp Assets/Earbuds.png Assets/Luma.icns LICENSE NOTICE.md Vendor/mediaremote-adapter.pl "$out/Contents/Resources/"
cp Vendor/LICENSE "$out/Contents/Resources/Adapter-LICENSE"
ditto Vendor/MediaRemoteAdapter.framework "$out/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign -f -s - "$out/Contents/Frameworks/MediaRemoteAdapter.framework"
if [[ "$mode" == public ]]; then
  ditto "$SPARKLE_DIR/Sparkle.framework" "$out/Contents/Frameworks/Sparkle.framework"
  cp "$SPARKLE_DIR/LICENSE" "$out/Contents/Resources/Sparkle-LICENSE"
  info="$out/Contents/Info.plist"
  plutil -insert SUFeedURL -string 'https://github.com/ShohruhPS/Luma/releases/latest/download/appcast.xml' "$info"
  plutil -insert SUPublicEDKey -string 'pwbKsXFVB214c0NTQ9E8n+bkhf0AZSmhBWYiY/8JYSk=' "$info"
  for key in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier SUEnableAutomaticChecks SUAutomaticallyUpdate; do
    plutil -insert "$key" -bool YES "$info"
  done
  plutil -insert SUScheduledCheckInterval -integer 86400 "$info"
fi
if [[ -n "${LUMA_SOURCE_ARCHIVE:-}" ]]; then
  cp "$LUMA_SOURCE_ARCHIVE" "$out/Contents/Resources/Luma-Source.zip"
fi
codesign -f -s - "$out"
codesign --verify --strict --deep "$out"
