#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

variant="${1:-Smoke}"
case "$variant" in Smoke|Release|Research) ;; *) echo 'Choose Smoke, Release, or Research.' >&2; exit 2 ;; esac

build_dir="$PWD/.build/$variant"
archive="$build_dir/BackToReading.xcarchive"
xcodegen generate
# Verify the exact package topology that WatchBridge expects.
xcodebuild archive -project BackToReading.xcodeproj -scheme BackToReading \
  -configuration "$variant" -destination 'generic/platform=iOS' -archivePath "$archive" \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload" artifacts
ditto "$archive/Products/Applications/BackToReading.app" "$stage/Payload/BackToReading.app"
phone="$stage/Payload/BackToReading.app"
watch="$phone/Watch/BackToReadingWatch.app"
test -f "$phone/Info.plist"
test -f "$watch/Info.plist"
phone_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$phone/Info.plist")
watch_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$watch/Info.plist")
companion_id=$(/usr/libexec/PlistBuddy -c 'Print :WKCompanionAppBundleIdentifier' "$watch/Info.plist")
test "$companion_id" = "$phone_id"
[[ "$watch_id" == "$phone_id".* ]]
test -x "$phone/BackToReading"
test -x "$watch/BackToReadingWatch"

if [[ "$variant" == Research ]]; then
  # Staging signature carries the entitlement request for the local installer to re-sign.
  codesign --force --sign - --entitlements Config/Health.entitlements "$watch"
  codesign --force --sign - --entitlements Config/Health.entitlements "$phone"
fi

ipa="$PWD/artifacts/BackToReading-$variant.ipa"
(cd "$stage" && ditto -c -k --norsrc Payload "$ipa")
unzip -t "$ipa"
(cd artifacts && shasum -a 256 "BackToReading-$variant.ipa" > "BackToReading-$variant.sha256")
