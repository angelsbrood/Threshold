#!/bin/zsh
# Builds and signs `errand`, outside the source tree. Prints the binary's path, and nothing else, on stdout.
# THRESHOLD_CACHE: where its products go; ~/Library/Caches/threshold-m10/errand unless it's set.
set -euo pipefail
here=${0:A:h}
cache=${THRESHOLD_CACHE:-$HOME/Library/Caches/threshold-m10/errand}/tool
swift build --package-path "$here" --scratch-path "$cache" >&2
bin=$(swift build --package-path "$here" --scratch-path "$cache" --show-bin-path)/errand
identity=$(security find-identity -v -p codesigning | awk '/"Apple Development: / { print $2; exit }')
codesign --force --sign "${identity:--}" --entitlements "$here/errand.entitlements" "$bin" >&2
print -r -- "$bin"
