#!/bin/bash
set -euo pipefail

source_dir="$(cd -- "$(dirname -- "$0")" && pwd)"
output_dir="$(dirname -- "$source_dir")/dist"
stage="$(mktemp -d "${TMPDIR:-/tmp}/kindle-build.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
module_cache="${KINDLE_SWIFT_MODULE_CACHE:-${TMPDIR:-/tmp}/kindle-swift-module-cache}"
app_name="BookPrice Watch.app"
archive_name="BookPrice-Watch-macOS.zip"
app="$stage/$app_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$output_dir"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
for architecture in arm64 x86_64; do
    xcrun swiftc -parse-as-library -sdk "$sdk" -target "${architecture}-apple-macos13.0" \
        -module-cache-path "$module_cache" \
        "$source_dir/TrackerCore.swift" "$source_dir/KindleWishlistApp.swift" \
        -o "$stage/KindleWishlist-$architecture"
done
xcrun lipo -create "$stage/KindleWishlist-arm64" "$stage/KindleWishlist-x86_64" \
    -output "$app/Contents/MacOS/KindleWishlist"
cp -- "$source_dir/Info.plist" "$app/Contents/Info.plist"
cp -- "$source_dir/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign "${KINDLE_SIGNING_IDENTITY:--}" "$app"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive_name"
/usr/bin/ditto "$app" "$output_dir/$app_name"
mv -- "$stage/$archive_name" "$output_dir/$archive_name"
printf '%s\n' "$output_dir/$archive_name"
