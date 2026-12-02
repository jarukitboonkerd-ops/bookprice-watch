#!/bin/bash
set -euo pipefail

source_dir="$(cd -- "$(dirname -- "$0")" && pwd)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/kindle-tests.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
xcrun swiftc -module-cache-path "$stage/cache" "$source_dir/TrackerCore.swift" \
    "$source_dir/Tests/main.swift" -o "$stage/test-tracker"
"$stage/test-tracker" "$@"
