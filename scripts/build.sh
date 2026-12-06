#!/bin/zsh
# Build Threshold's host tool, guest helper or apps, outside the source tree.
#
#   scripts/build.sh host    threshold-dev, signed ad hoc with the virtualization entitlement
#   scripts/build.sh guest   threshold-guest, a static aarch64 Linux binary
#   scripts/build.sh ios-tests   ThresholdKit's iOS targets' tests (Envelope, Fields) in the
#                                iOS Simulator; set THRESHOLD_SIMULATOR to a device's name or UDID
#   scripts/build.sh link-sim    the phone's side of the link in the iOS Simulator, against
#                                threshold-dev link serve --test on this Mac (same variable)
#   scripts/build.sh pair-sim    Threshold for iPhone pairs in the iOS Simulator with
#                                threshold-dev link serve --test --enroll, pairs again, and
#                                is refused a spent code
#   scripts/build.sh mac-app     Threshold for macOS (Apps/Threshold.xcodeproj), team-signed
#   scripts/build.sh ios-app     Threshold for iPhone, for the iOS Simulator
#   scripts/build.sh ios-app device   … for an iPhone, team-signed
#
# The apps build with automatic signing and -allowProvisioningUpdates, so Xcode may fetch or
# renew their development profiles. Their derived data is in ~/Library/Caches/threshold-xcode/Apps.
#
# Build output goes to stderr. The built binary's or app's path is the only thing printed on stdout.
#
# Products live under ~/Library/Caches/threshold-spm. Synced folders get extended
# attributes stamped onto their files, and codesign rejects binaries that carry them.
set -euo pipefail

repo=${0:A:h:h}
cache=$HOME/Library/Caches/threshold-spm
guest_swift=6.4.3   # must match the installed Static Linux SDK
apps_data=$HOME/Library/Caches/threshold-xcode/Apps

# An iPhone simulator: THRESHOLD_SIMULATOR, or the first on the newest iOS runtime.
simulator() {
  local device=${THRESHOLD_SIMULATOR:-$(xcrun simctl list devices available -j |
    /usr/bin/python3 -c 'import json, sys
for runtime, devices in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    phones = [d["udid"] for d in devices if "iOS" in runtime and d["name"].startswith("iPhone")]
    if phones: print(phones[0]); break')}
  [[ -n $device ]] || { print -u2 "No iPhone simulator is available."; exit 1; }
  print -r -- "$device"
}

# Builds an app's scheme for a destination, and prints the app's path.
app_build() {
  local scheme=$1 destination=$2 products=$3
  xcodebuild build -project "$repo/Apps/Threshold.xcodeproj" -scheme "$scheme" -configuration Debug \
    -destination "$destination" -derivedDataPath "$apps_data" -allowProvisioningUpdates >&2
  print -r -- "$apps_data/Build/Products/$products/Threshold.app"
}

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
    # LinkSimulatorTests skip here: they need link-sim's server.
    device=$(simulator)
    cd "$repo/ThresholdKit"
    xcodebuild test -scheme ThresholdKit-iOS -destination "platform=iOS Simulator,id=$device" \
      -derivedDataPath "$HOME/Library/Caches/threshold-xcode/ThresholdKit" >&2
    ;;
  link-sim)
    # The Simulator shares this Mac's network, so it finds the test listener by Bonjour. The
    # material (a test CA's DER and two clients' PKCS#12) reaches the tests base64 in
    # TEST_RUNNER_LINK_*. It and the server's link.jsonl stay in $cache/link-sim.
    device=$(simulator)
    bin=$("$0" host)
    material=$cache/link-sim
    rm -rf "$material"
    "$bin" link serve --test --out "$material" >&2 &
    server=$!
    trap 'kill -INT $server 2>/dev/null; wait $server 2>/dev/null' EXIT
    for _ in {1..80}; do [[ -f $material/port.txt ]] && break; sleep 0.25; done
    [[ -f $material/port.txt ]] || { print -u2 "threshold-dev link serve --test didn't start."; exit 1; }
    export TEST_RUNNER_LINK_CA=$(base64 -i "$material/ca.der")
    export TEST_RUNNER_LINK_CLIENT=$(base64 -i "$material/client.p12")
    export TEST_RUNNER_LINK_FOREIGN=$(base64 -i "$material/foreign.p12")
    cd "$repo/ThresholdKit"
    xcodebuild test -scheme ThresholdKit-iOS -destination "platform=iOS Simulator,id=$device" \
      -only-testing:LinkSimulatorTests -derivedDataPath "$HOME/Library/Caches/threshold-xcode/ThresholdKit" >&2
    ;;
  pair-sim)
    # Threshold for iPhone (Debug, Simulator) pairs with the test server, pairs again, then
    # presents the second code again, which must be refused as spent. Each round, the app prints
    # the result and its checks as PAIRSIM lines and exits; the re-pair's checks include the old
    # certificate's refusal. Then the server's link log must hold two pairings and the refusal.
    # The server prints each pairing code's payload as the only line on its stdout, read here
    # through a coprocess, so the token goes from the server to the app's launch arguments and
    # is never written to a file.
    device=$(simulator)
    bin=$("$0" host)
    app=$("$0" ios-app simulator)
    material=$cache/pair-sim
    rm -rf "$material"
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    xcrun simctl install "$device" "$app" >&2
    coproc "$bin" link serve --test --enroll --out "$material"
    server=$!
    trap 'kill -INT $server 2>/dev/null; wait $server 2>/dev/null' EXIT
    failures=0
    for round in pairing re-pair spent; do
      if [[ $round != spent ]]; then
        read -r -t 30 -p payload || { print -u2 "No pairing code came from threshold-dev link serve --test --enroll."; exit 1; }
      fi
      print -u2 "[pair-sim] $round"
      # A watchdog, in case the app never gets to exit.
      ( sleep 120; xcrun simctl terminate "$device" moon.Threshold 2>/dev/null ) &
      watchdog=$!
      lines=$(xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold -ThresholdPairSim "$payload" 2>&1 | grep '^PAIRSIM' || true)
      kill $watchdog 2>/dev/null || true
      print -u2 -r -- "$lines"
      [[ $lines == *"PAIRSIM done"* ]] || { print -u2 "[pair-sim] FAIL $round: the app didn't finish"; failures=$((failures + 1)); }
      if [[ $round == spent ]]; then
        [[ $lines == *"PAIRSIM FAIL pairing: "*"(enroll-token)"* ]] || { print -u2 "[pair-sim] FAIL $round: the spent code wasn't refused with enroll-token"; failures=$((failures + 1)); }
        [[ $lines == *"PAIRSIM PASS the pairing before is kept"* ]] || { print -u2 "[pair-sim] FAIL $round: the pairing before wasn't kept"; failures=$((failures + 1)); }
        continue
      fi
      wanted=("PAIRSIM PASS paired" "PAIRSIM PASS a session opens" "PAIRSIM PASS the container scan")
      [[ $round == re-pair ]] && wanted+=("PAIRSIM PASS the old certificate is refused")
      for line in "${wanted[@]}"; do
        [[ $lines == *"$line"* ]] || { print -u2 "[pair-sim] FAIL $round: no \"${line#PAIRSIM }\" line"; failures=$((failures + 1)); }
      done
      [[ $lines != *"PAIRSIM FAIL"* ]] || failures=$((failures + 1))
    done
    # The server's side: two pairings, the spent code refused, and sessions on two leaves.
    summary=$(/usr/bin/python3 -I -c 'import json, sys
entries = [json.loads(line) for line in open(sys.argv[1])]
paired = sum(e["event"] == "paired" for e in entries)
spent = sum(e["event"] == "refused" and e.get("code") == "enroll-token" for e in entries)
peers = len({e["peer"] for e in entries if e["event"] == "opened" and "peer" in e})
print(paired, spent, peers)' "$material/link.jsonl")
    print -u2 "[pair-sim] the server's log: pairings, spent-code refusals, leaves with sessions: $summary"
    [[ $summary == "2 1 2" ]] || { print -u2 "[pair-sim] FAIL the server's log isn't 2 pairings, 1 refusal, 2 leaves"; failures=$((failures + 1)); }
    if (( failures > 0 )); then
      print -u2 "[pair-sim] $failures check(s) failed"
      exit 1
    fi
    print -u2 "[pair-sim] all checks passed"
    ;;
  mac-app)
    app_build Threshold-macOS "platform=macOS" Debug
    ;;
  ios-app)
    case ${2:-simulator} in
      simulator) app_build Threshold-iOS "generic/platform=iOS Simulator" Debug-iphonesimulator ;;
      device)    app_build Threshold-iOS "generic/platform=iOS" Debug-iphoneos ;;
      *) print -u2 "usage: scripts/build.sh ios-app [simulator|device]"; exit 64 ;;
    esac
    ;;
  *)
    print -u2 "usage: scripts/build.sh host|guest|ios-tests|link-sim|pair-sim|mac-app|ios-app [simulator|device]"
    exit 64
    ;;
esac
