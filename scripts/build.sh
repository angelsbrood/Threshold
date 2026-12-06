#!/bin/zsh
# Build Threshold's host tool or guest helper, outside the source tree.
#
#   scripts/build.sh host    threshold-dev, signed ad hoc with the virtualization entitlement
#   scripts/build.sh guest   threshold-guest, a static aarch64 Linux binary
#   scripts/build.sh ios-tests   ThresholdKit's iOS targets' tests (Envelope, Fields) in the
#                                iOS Simulator; set THRESHOLD_SIMULATOR to a device's name or UDID
#
# Build output goes to stderr. The built binary's path is the only thing printed on stdout.
#
# Products live under ~/Library/Caches/threshold-spm. Synced folders get extended
# attributes stamped onto their files, and codesign rejects binaries that carry them.
set -euo pipefail

repo=${0:A:h:h}
cache=$HOME/Library/Caches/threshold-spm
guest_swift=6.4.3   # must match the installed Static Linux SDK

case ${1:-} in
  host)
    args=(--package-path "$repo/Tools/threshold-dev" --scratch-path "$cache/threshold-dev")
    swift build "${args[@]}" >&2
    bin=$(swift build "${args[@]}" --show-bin-path)/threshold-dev
    codesign --force --sign - --entitlements "$repo/Tools/threshold-dev/threshold-dev.entitlements" "$bin" >&2
    print -r -- "$bin"
    ;;
  guest)
    toolchain=$HOME/Library/Developer/Toolchains/swift-$guest_swift-RELEASE.xctoolchain
    if [[ ! -d $toolchain ]]; then
      print -u2 "Swift $guest_swift toolchain not found at $toolchain. See README.md, Requirements."
      exit 1
    fi
    id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$toolchain/Info.plist")
    args=(--package-path "$repo/Guest/helper" --scratch-path "$cache/guest-helper"
          --swift-sdk aarch64-swift-linux-musl -c release
          # Stripped at link time: with Foundation and its ICU data, unstripped is 137 MB, stripped 54 MB.
          -Xlinker --strip-all)
    xcrun --toolchain "$id" swift build "${args[@]}" >&2
    print -r -- "$(xcrun --toolchain "$id" swift build "${args[@]}" --show-bin-path)/threshold-guest"
    ;;
  ios-tests)
    # The shared scheme ThresholdKit-iOS holds only targets that build for iOS: the
    # package's own scheme would build CleanRoom, which needs Virtualization.
    device=${THRESHOLD_SIMULATOR:-$(xcrun simctl list devices available -j |
      /usr/bin/python3 -c 'import json, sys
for runtime, devices in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    phones = [d["udid"] for d in devices if "iOS" in runtime and d["name"].startswith("iPhone")]
    if phones: print(phones[0]); break')}
    [[ -n $device ]] || { print -u2 "No iPhone simulator is available."; exit 1; }
    cd "$repo/ThresholdKit"
    xcodebuild test -scheme ThresholdKit-iOS -destination "platform=iOS Simulator,id=$device" \
      -derivedDataPath "$HOME/Library/Caches/threshold-xcode/ThresholdKit" >&2
    ;;
  *)
    print -u2 "usage: scripts/build.sh host|guest|ios-tests"
    exit 64
    ;;
esac
