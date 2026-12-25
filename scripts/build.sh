#!/bin/zsh
# Build Threshold's host tool, guest helper or apps, outside the source tree.
#
#   scripts/build.sh host    threshold-dev, signed ad hoc with the virtualization entitlement
#   scripts/build.sh guest   threshold-guest, a static aarch64 Linux binary
#   scripts/build.sh ios-tests   ThresholdKit's iOS targets' tests (Envelope, Fields, Grants, Household) in the
#                                iOS Simulator; set THRESHOLD_SIMULATOR to a device's name or UDID
#   scripts/build.sh link-sim    the phone's side of the link in the iOS Simulator, against
#                                threshold-dev link serve --test on this Mac (same variable)
#   scripts/build.sh pair-sim    Threshold for iPhone pairs in the iOS Simulator with
#                                threshold-dev link serve --test --enroll, pairs again, and
#                                is refused a spent code
#   scripts/build.sh auth-sim    Threshold for iPhone answers the Mac's ask in the iOS Simulator,
#                                with simulated Face ID: approve, decline and a non-match
#   scripts/build.sh task-sim    Threshold for iPhone's own tasks in the iOS Simulator, run as
#                                Threshold for macOS runs them, on L·–·I by default
#   scripts/build.sh ui-tests    Threshold for iPhone's UI tests in the iOS Simulator, against
#                                its fixture: a made-up Mac in memory, with no network
#   scripts/build.sh journal-seed  the demo headache journal written into the Simulator's Health
#                                under Threshold's own source, through iOS's Health sheet
#   scripts/build.sh journal-delete  Threshold's own journal samples deleted from the Simulator's
#                                Health, none of its own read back (after journal-seed)
#   scripts/build.sh strings    syncs the iPhone app's String Catalogs (Apps/iOS's and its Live
#                                Activity's, Apps/iOSActivity's) with their code: a command-line
#                                build extracts but doesn't write them
#   scripts/build.sh moments     the five moments' screens (MomentsShots), each with the
#                                accessibility audit, in light, dark and the largest text size,
#                                exported to tasks/moments/rebuilt/<pass>/
#   scripts/build.sh vault-check [simulator|device]   the vault's checks on a Keychain: the
#                                Simulator's, or an iPhone's (THRESHOLD_DEVICE, unlocked)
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
#
# THRESHOLD_CACHE moves all of it under one root, so a second worktree can build beside this
# one without overwriting its products or apps (milestone 6): <root>/spm for the products,
# <root>/xcode/Apps and <root>/xcode/ThresholdKit for the derived data. Unset, the paths
# above stay as they are.
set -euo pipefail

repo=${0:A:h:h}
if [[ -n ${THRESHOLD_CACHE:-} ]]; then
  cache=${THRESHOLD_CACHE:a}/spm
  xcode_data=${THRESHOLD_CACHE:a}/xcode
else
  cache=$HOME/Library/Caches/threshold-spm
  xcode_data=$HOME/Library/Caches/threshold-xcode
fi
guest_swift=6.4.3   # must match the installed Static Linux SDK
# Every build keeps to the versions its Package.resolved names, and fails if it can't (milestone 9):
# left to itself, a tool build in a cache from another checkout moved 12 packages to newer ones.
# That stops a version the manifest refuses, not another one it allows: git shows such a change, and
# the tool's .source says "+uncommitted". Xcode reads ThresholdKit's file. A package added or moved
# is a change to those files, committed.
swift_pins=--only-use-versions-from-resolved-file
xcode_pins=-onlyUsePackageVersionsFromResolvedFile
apps_data=$xcode_data/Apps
kit_data=$xcode_data/ThresholdKit

# An iPhone simulator: THRESHOLD_SIMULATOR, or the first on the newest iOS runtime. With
# "unfolded", the first that doesn't fold: XCTest's swipes didn't scroll a list on the iPhone
# Duo Simulator, where they did on an iPhone 18 Pro (2026-12-07).
simulator() {
  local device=${THRESHOLD_SIMULATOR:-$(xcrun simctl list devices available -j |
    /usr/bin/python3 -c 'import json, sys
unfolded = sys.argv[1:] == ["unfolded"]
for runtime, devices in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    phones = [d["udid"] for d in devices if "iOS" in runtime and d["name"].startswith("iPhone") and not (unfolded and "Duo" in d["name"])]
    if phones: print(phones[0]); break' "$@")}
  [[ -n $device ]] || { print -u2 "No iPhone simulator is available."; exit 1; }
  print -r -- "$device"
}

# Enrols Face ID on a booted Simulator, and reads it back until it's kept. The setting is a
# notification's state, which lasts only while a process there holds that name: for some seconds
# after a boot none does, and one set then was lost, so the app found no Face ID set up (1 round in
# 11, 2026-12-23).
enrol_face_id() {
  local name=com.apple.BiometricKit.enrollmentChanged state= try
  for try in {1..60}; do
    xcrun simctl spawn "$1" notifyutil -s $name 1
    xcrun simctl spawn "$1" notifyutil -p $name
    sleep 1
    state=$(xcrun simctl spawn "$1" notifyutil -g $name)
    [[ $state == *" 1" ]] && { print -u2 "[face-id] enrolled, at try $try"; return; }
  done
  print -u2 "Face ID wasn't kept enrolled on the Simulator, in 60 tries."; exit 1
}

# Builds an app's scheme for a destination, and prints the app's path.
app_build() {
  local scheme=$1 destination=$2 products=$3
  xcodebuild build $xcode_pins -project "$repo/Apps/Threshold.xcodeproj" -scheme "$scheme" -configuration Debug \
    -destination "$destination" -derivedDataPath "$apps_data" -allowProvisioningUpdates >&2
  print -r -- "$apps_data/Build/Products/$products/Threshold.app"
}

case ${1:-} in
  host)
    args=(--package-path "$repo/Tools/threshold-dev" --scratch-path "$cache/threshold-dev" $swift_pins)
    swift build "${args[@]}" >&2
    bin=$(swift build "${args[@]}" --show-bin-path)/threshold-dev
    # Signed with the Apple Development identity, by its hash, when there is one: then the
    # login keychain's "Always Allow" for Threshold's oMLX key names the team, not this
    # build's code hash, and lasts across rebuilds. Ad hoc otherwise.
    identity=$(security find-identity -v -p codesigning | awk '/"Apple Development: / { print $2; exit }')
    codesign --force --sign "${identity:--}" --entitlements "$repo/Tools/threshold-dev/threshold-dev.entitlements" "$bin" >&2
    # The commit this binary came from, for a pass's header (BuildSource): "+uncommitted" when
    # any file git doesn't ignore differed from it, and the binary's time after signing, so a
    # binary rebuilt or re-signed outside this script reads as unrecorded. Then the toolchain
    # that built it (milestone 8, A6), Xcode's build and Swift's version: "xcode-27C47/swift-6.4.4".
    source=$(git -C "$repo" rev-parse --short HEAD)
    [[ -z $(git -C "$repo" status --porcelain) ]] || source+="+uncommitted"
    xcode=$(xcodebuild -version | awk '/^Build version/ { print $3 }')
    swift=$(swift --version 2>/dev/null | sed -nE 's/.*Swift version ([0-9.]+).*/\1/p' | head -1)
    print -r -- "$source $(stat -f %m "$bin") xcode-$xcode/swift-$swift" > "$bin.source"
    print -r -- "$bin"
    ;;
  guest)
    toolchain=$HOME/Library/Developer/Toolchains/swift-$guest_swift-RELEASE.xctoolchain
    if [[ ! -d $toolchain ]]; then
      print -u2 "Swift $guest_swift toolchain not found at $toolchain. See README.md, Requirements."
      exit 1
    fi
    id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$toolchain/Info.plist")
    args=(--package-path "$repo/Guest/helper" --scratch-path "$cache/guest-helper" $swift_pins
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
    xcodebuild test $xcode_pins -scheme ThresholdKit-iOS -destination "platform=iOS Simulator,id=$device" \
      -derivedDataPath "$kit_data" >&2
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
    xcodebuild test $xcode_pins -scheme ThresholdKit-iOS -destination "platform=iOS Simulator,id=$device" \
      -only-testing:LinkSimulatorTests -derivedDataPath "$kit_data" >&2
    ;;
  pair-sim)
    # Threshold for iPhone (Debug, Simulator) pairs with the test server, pairs again, then
    # presents the second code again, which must be refused as spent. Each round, the app prints
    # the result and its checks as PAIRSIM lines and exits; the re-pair's checks include the old
    # certificate's refusal. Each pairing must keep a context entry the app wrote before it,
    # and write the household's seed again (milestone 5, item 1). Then the server's link log
    # must hold two pairings and the refusal.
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
      lines=$(xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold -ThresholdPairSim "$payload" -ThresholdSeedHousehold 2>&1 | grep '^PAIRSIM' || true)
      kill $watchdog 2>/dev/null || true
      print -u2 -r -- "$lines"
      [[ $lines == *"PAIRSIM done"* ]] || { print -u2 "[pair-sim] FAIL $round: the app didn't finish"; failures=$((failures + 1)); }
      if [[ $round == spent ]]; then
        [[ $lines == *"PAIRSIM FAIL pairing: "*"(enroll-token)"* ]] || { print -u2 "[pair-sim] FAIL $round: the spent code wasn't refused with enroll-token"; failures=$((failures + 1)); }
        [[ $lines == *"PAIRSIM PASS the pairing before is kept"* ]] || { print -u2 "[pair-sim] FAIL $round: the pairing before wasn't kept"; failures=$((failures + 1)); }
        continue
      fi
      wanted=("PAIRSIM PASS paired" "PAIRSIM PASS pairing kept the written entry" "PAIRSIM PASS a session opens" "PAIRSIM PASS the container scan")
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
  auth-sim)
    # Six rounds against threshold-dev link serve --test --enroll --ask, each pairing anew,
    # the household seeded: the app grants the context, answers the draw's question (Studio,
    # Don't for the entry), and answers the server's ask through the release sheet's review:
    # approve (Show Details, then Send inside the 30 s), send (one tap, one Face ID), late (Send
    # past the 30 s, so Face ID asks again), decline and a Face ID non-match, printing AUTHSIM
    # lines, never a value. Face ID is
    # enrolled and its matches posted with notifyutil (probe 3): the app prints "AWAIT match"
    # or "AWAIT nomatch", and "SHOT <stage>" when the sheet is at that stage (arrived, reviewing
    # with the values, sent), for a screenshot, sheet-<stage>.png. The
    # server prints how each ask ended as an "ASK" line. The Simulator enforces no access
    # control, so this checks the flow; the gating is checked on the iPhone (probe 3). A fresh
    # Simulator asks once to allow Face ID for the app; tap Allow, and the grant stays.
    # Milestone 9, C2: after the order's six rounds, the every-site round (send:sites): on one
    # pairing, the server asks for each development site's commitment in turn (--ask-sites:
    # each site's first ask the kit walks to its signal), then the probe's bid, and the app
    # sends each with one Face ID, its sheet's words checked by C1's rule and read off the
    # screen (sheet-arrived-<host>.png each). The journal is seeded first, for the visits, as
    # it is for a visit's round or the showtimes' alone. A
    # match is posted again every few seconds until the app moves on (a fresh Simulator's first
    # Face ID can miss the first post); a non-match is posted once.
    device=$(simulator)
    bin=$("$0" host)
    app=$("$0" ios-app simulator)
    material=$cache/auth-sim
    rm -rf "$material"
    mkdir -p "$material"
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    # The app goes first, and its Live Activities with it. One an earlier run left alive had its
    # service open the app within 0.2 s of the launch below, whose arguments were then lost: the
    # app sat there, and the round printed nothing for three minutes (2 of 5, 2026-12-23). Its
    # Health grant goes too, so any round that reads the journal seeds it, below.
    xcrun simctl uninstall "$device" moon.Threshold >&2 || true
    xcrun simctl install "$device" "$app" >&2
    enrol_face_id "$device"
    # AUTH_SIM_ROUNDS: the rounds instead, such as "send:signIn" (milestone 8, C3: the clinic's sign-in)
    # or "send:visit" (C5: the clinic's visit, with the note and summary from the seeded journal),
    # or "pick:showtimes" alone (C6: the cinema's showtimes as a choice, the journal's marks
    # checked on the phone against the scenario's labels, the pick back alone; no Face ID).
    rounds=(${=AUTH_SIM_ROUNDS:-approve:order send:order send:unsure late:order decline:order nomatch:order send:sites})
    kinds=${(j:,:)${${rounds[@]#*:}:#sites}}
    serving=(--ask)
    [[ -n $kinds ]] && serving+=(--ask-samples "$kinds")
    others=(${rounds:#pick:showtimes})
    if (( ${#others} == 0 )); then
      serving=(--showtimes)
    elif [[ $kinds == *showtimes* ]]; then
      print -u2 "pick:showtimes rounds run on their own: AUTH_SIM_ROUNDS=\"pick:showtimes\""; exit 1
    fi
    if (( ${rounds[(I)send:sites]} )); then
      [[ ${rounds[-1]} == send:sites && ${#${(M)rounds:#*:sites}} == 1 ]] || { print -u2 "send:sites is the last round, once"; exit 1; }
      serving+=(--ask-sites)
    fi
    if [[ "${rounds[*]} " == *:(visit|showtimes|sites)\ * ]]; then
      "$0" journal-seed || { print -u2 "[auth-sim] the journal wasn't seeded, for the visits"; exit 1; }
    fi
    # The scenario's labels: the rows the seeded journal's trigger check marks, and the row picked.
    cinema=$repo/Eval/outlined/ostlemere-cinemas.json
    marks=$(python3 -c 'import json,sys; print(",".join(json.load(open(sys.argv[1]))["asks"][0]["marked"]))' "$cinema")
    # The showing its expected facts choose, read through the cinema's own record.
    picked=$("$bin" scenarios target "$cinema" --ask 0 | python3 -c 'import json,sys; print(json.load(sys.stdin)["lines"][0]["item"])')
    coproc "$bin" link serve --test --enroll $serving --out "$material" 2>"$material/server.txt"
    server=$!
    trap 'kill -INT $server 2>/dev/null; wait $server 2>/dev/null' EXIT
    failures=0
    for round in $rounds; do
      mode=${round%%:*}
      kind=${round#*:}
      read -r -t 30 -p payload || { print -u2 "No pairing code came from threshold-dev link serve --test --enroll --ask."; exit 1; }
      print -u2 "[auth-sim] $mode, $kind"
      asks_before=$(grep -c '^\[link\] ASK ' "$material/server.txt" || true)
      # The every-site round answers each site's ask in turn: up to an hour.
      ( sleep $([[ $kind == sites ]] && echo 3600 || echo 180); xcrun simctl terminate "$device" moon.Threshold 2>/dev/null ) &
      watchdog=$!
      log=$material/$mode-$kind.txt
      : > "$log"
      # A visit (milestone 8, C5) reads the journal `journal-seed` wrote: the standing grant on.
      health=()
      [[ $kind == visit || $kind == showtimes || $kind == sites ]] && health=(-ThresholdAuthSimHealth)
      [[ $kind == showtimes ]] && health+=(-ThresholdAuthSimMarks "$marks" -ThresholdAuthSimPick "$picked")
      xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold \
          -ThresholdPairSim "$payload" -ThresholdAuthSim "$([[ $kind == sites ]] && echo sites || echo $mode)" -ThresholdSeedHousehold $health 2>&1 |
        while IFS= read -r line; do
          line=${line%$'\r'}
          [[ $line == PAIRSIM* || $line == AUTHSIM* ]] || continue
          print -r -- "$line" >> "$log"
          print -u2 -r -- "$line"
          case $line in
            "AUTHSIM AWAIT match")
              print -u2 -r -- "[auth-sim] load at Face ID: $(sysctl -n vm.loadavg)"
              # Posted again until the app prints its next line, so one that came before the
              # Face ID sheet still lands; a later AWAIT starts its own.
              awaited=$(wc -l < "$log")
              ( sleep 1.5
                for _ in {1..6}; do
                  (( $(wc -l < "$log") > awaited )) && break
                  xcrun simctl spawn "$device" notifyutil -p com.apple.BiometricKit_Sim.pearl.match
                  sleep 2.5
                done ) &
              ;;
            "AUTHSIM AWAIT nomatch")
              ( sleep 1.5; xcrun simctl spawn "$device" notifyutil -p com.apple.BiometricKit_Sim.pearl.nomatch ) &
              ;;
            "AUTHSIM SHOT "*)
              # The sheet's stage, named (milestone 6: arrived, reviewing, sent). A foldable
              # has two displays, and simctl asks which: each is taken.
              # The app waits for the capture to be done before it goes on: a Face ID asked
              # while the screen is captured missed its 5 s to bring up its UI (-1000).
              shot=sheet-${line#AUTHSIM SHOT }
              {
                xcrun simctl io "$device" screenshot "$material/$shot.png" >>"$material/shots.txt" 2>&1 ||
                  for d in $(xcrun simctl io "$device" screenshot "$material/displays.png" 2>&1 | sed -n 's/.*--display=\([0-9]*\).*/\1/p'); do
                    xcrun simctl io "$device" screenshot --display="$d" "$material/$shot-$d.png" >/dev/null 2>&1
                  done
                xcrun simctl spawn "$device" notifyutil -p moon.Threshold.authsim.shot
              } &
              ;;
          esac
        done
      kill $watchdog 2>/dev/null || true
      lines=$(<"$log")
      [[ $lines == *"PAIRSIM done"* ]] || { print -u2 "[auth-sim] FAIL $mode, $kind: the app didn't finish"; failures=$((failures + 1)); }
      [[ $lines != *" FAIL "* ]] || failures=$((failures + 1))
      if [[ $kind == showtimes ]]; then
        # The cinema's (C6): the choice came, and the server's CHOICE line has the pick alone.
        [[ $lines == *"AUTHSIM PASS the choice came"* ]] || { print -u2 "[auth-sim] FAIL $mode, $kind: no choice came"; failures=$((failures + 1)); }
        for _ in {1..40}; do grep -q '^\[link\] CHOICE ' "$material/server.txt" && break; sleep 0.25; done
        choice=$(grep '^\[link\] CHOICE ' "$material/server.txt" | tail -1)
        print -u2 -r -- "[auth-sim] the server: ${choice:-no CHOICE line}"
        [[ $choice == "[link] CHOICE picked: row 4 of 9, 0 dropped; the answer decoded as the pick alone"* ]] ||
          { print -u2 "[auth-sim] FAIL $mode, $kind: the server's CHOICE line isn't the fourth row's pick, alone"; failures=$((failures + 1)); }
        continue
      fi
      if [[ $kind == sites ]]; then
        # Every site's (C2): the server asked for each, and each was released with its proof,
        # verified, for the commitment it asked about; the app answered as many.
        for _ in {1..40}; do grep -q '^\[link\] SITES \(done\|not\)' "$material/server.txt" && break; sleep 0.25; done
        asked=$(sed -n 's/^\[link\] SITES \([0-9]*\) commitment.*/\1/p' "$material/server.txt" | head -1)
        # The round's asks first, then its releases: the rounds before it ended some asks
        # otherwise, so counting past them among the releases alone would skip the round's first.
        released=$(grep '^\[link\] ASK ' "$material/server.txt" | tail -n +$((asks_before + 1)) | grep '^\[link\] ASK released: faceID, ' |
          grep -c 'with its proof, verified against the paired release key, for the .* it asked about (' || true)
        otherwise=$(grep '^\[link\] ASK ' "$material/server.txt" | tail -n +$((asks_before + 1)) | grep -vc '^\[link\] ASK released: faceID, ' || true)
        answered=$(sed -n 's/^AUTHSIM answered \([0-9]*\) ask.*/\1/p' "$log")
        print -u2 -r -- "[auth-sim] every site: $released of ${asked:-?} released and verified, $otherwise ended otherwise; the app answered ${answered:-none}"
        [[ -n $asked && $released == $asked && $otherwise == 0 && $answered == $asked ]] ||
          { print -u2 "[auth-sim] FAIL $mode, $kind: not every site's commitment was released and verified"; failures=$((failures + 1)); }
        continue
      fi
      [[ $lines == *"AUTHSIM PASS the ask came"* ]] || { print -u2 "[auth-sim] FAIL $mode, $kind: no ask came"; failures=$((failures + 1)); }
      # The server's side: one more ASK line, and how it ended.
      for _ in {1..40}; do
        (( $(grep -c '^\[link\] ASK ' "$material/server.txt" || true) > asks_before )) && break
        sleep 0.25
      done
      ask=$(grep '^\[link\] ASK ' "$material/server.txt" | tail -n +$((asks_before + 1)) | head -1)
      print -u2 -r -- "[auth-sim] the server: ${ask:-no ASK line}"
      case $mode:$kind in
        # Whose details (milestone 9): the default's suggested and Studio picked, nobody's suggested and
        # Studio picked, and, in the late round, the default's as suggested.
        approve:order|send:order) wanted="ASK released: faceID, 10 field(s), 5 from the default, from whom the person picked, with its proof, verified against the paired release key, for the order it asked about (" ;;
        send:unsure) wanted="ASK released: faceID, 10 field(s), 5 from the default, from whom the person picked, with its proof, verified against the paired release key, for the unsure it asked about (" ;;
        late:order) wanted="ASK released: faceID, 10 field(s), 0 from the default, from whom the ask suggested, with its proof, verified against the paired release key, for the order it asked about (" ;;
        send:visit) wanted="2 of 2 piece(s) of the person's own (note, summary), the signature over what the commitment makes" ;;
        send:*) wanted="with its proof, verified against the paired release key, for the $kind it asked about (" ;;
        *)       wanted="ASK no release: declined on the iPhone (the person tapped Don't Approve)" ;;
      esac
      [[ $ask == *"$wanted"* && ( $mode != send || $ask == "[link] ASK released: faceID, "* ) ]] ||
        { print -u2 "[auth-sim] FAIL $mode, $kind: the server's ASK line isn't \"$wanted\""; failures=$((failures + 1)); }
      # Before it, the context and the question (milestone 5, item 2): Don't for the entry.
      [[ $(grep '^\[link\] QUESTION ' "$material/server.txt" | tail -n +$((asks_before + 1)) | head -1) == *"QUESTION answered: 0 of 1 ask-first entry allowed"* ]] ||
        { print -u2 "[auth-sim] FAIL $mode, $kind: the server's QUESTION line isn't the answer given"; failures=$((failures + 1)); }
    done
    if (( failures > 0 )); then
      print -u2 "[auth-sim] $failures check(s) failed"
      exit 1
    fi
    print -u2 "[auth-sim] all checks passed; the sheet's screenshots are in $material (sheet-*.png)"
    ;;
  grant-sim)
    # Milestone 6 grants, item 7: the calendar task end to end, GRANT_SIM_ROUNDS times (5 by
    # default), against threshold-dev link serve --test --enroll --grant. Each round pairs anew,
    # the household and the synthetic calendar seeded, and calendar access allowed first. The
    # server's desk runs run --provider scripted's run with the phone's context, the grant asked
    # over the link, and the canary row; the app (-ThresholdGrantSim) allows the grant once and
    # checks the card against its broker's log, printing GRANTSIM lines. Then the canary must be
    # in nothing of the Mac's: the run's folder, the link log or the server's lines.
    # GRANT_SIM_CONTROL=paste-canary or misreport runs one round of a row's positive control,
    # which must fail that row. GRANT_SIM_JUDGE=scripted uses the scripted judge, for a
    # Simulator without Apple's on-device model. GRANT_SIM_LOCAL=omlx runs the draw, the brief's
    # writer and the judge on oMLX, and the server prints the brief as a "GRANT BRIEF" line. The
    # stand-in agent doesn't read the brief, so the judge may stop its order when the draw adds the
    # person's preferences; the round's rows and brief are what it checks.
    # GRANT_SIM_PROVIDER=claude runs the agent for real (with the stand-ins' layer its run stops
    # at the signal as not judged: they decide nothing from the ask), and GRANT_SIM_CLAUDE_CAP raises the
    # milestone's Claude requests in all above milestone 5's 400, for milestone 6 work.
    device=$(simulator)
    bin=$("$0" host)
    app=$("$0" ios-app simulator)
    material=$cache/grant-sim
    rm -rf "$material"
    mkdir -p "$material"
    control=${GRANT_SIM_CONTROL:-none}
    rounds=${GRANT_SIM_ROUNDS:-5}
    [[ $control == none ]] || rounds=1
    judge=()
    [[ ${GRANT_SIM_JUDGE:-model} == scripted ]] && judge=(-ThresholdScriptedJudge)
    canary="Orchid Room 7Q4X"  # SyntheticCalendar.canary: the title the server never prints
    # GRANT_SIM_SOURCE=health (milestone 8, C4): the standing Health grant's hours, on the
    # journal `journal-seed` wrote; the canary is the journal's.
    source=${GRANT_SIM_SOURCE:-calendar}
    phone=(-ThresholdSeedCalendar)
    [[ $source == health ]] && { canary="Juniper Ledger 4K9W"; phone=(-ThresholdGrantSimHealth); }  # SyntheticJournal.canary
    provider=${GRANT_SIM_PROVIDER:-scripted}
    serve=(--grant-control "$control" --grant-source "$source" --grant-provider "$provider" --grant-local "${GRANT_SIM_LOCAL:-scripted}")
    [[ -n ${GRANT_SIM_CLAUDE_CAP:-} ]] && serve+=(--claude-milestone-cap "$GRANT_SIM_CLAUDE_CAP")
    # A real agent's run takes minutes; the stand-in's, seconds.
    wait_for=600
    [[ $provider == scripted ]] || wait_for=1200
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    xcrun simctl install "$device" "$app" >&2
    xcrun simctl privacy "$device" grant calendar moon.Threshold >&2
    coproc "$bin" link serve --test --enroll --grant "${serve[@]}" --out "$material" 2>"$material/server.txt"
    server=$!
    trap 'kill -INT $server 2>/dev/null; wait $server 2>/dev/null' EXIT
    failures=0
    for round in $(seq 1 $rounds); do
      read -r -t 30 -p payload || { print -u2 "No pairing code came from threshold-dev link serve --test --enroll --grant."; exit 1; }
      print -u2 "[grant-sim] round $round ($control)"
      grants_before=$(grep -c '^\[link\] GRANT [pf]' "$material/server.txt" || true)
      ( sleep $wait_for; xcrun simctl terminate "$device" moon.Threshold 2>/dev/null ) &
      watchdog=$!
      : > "$material/round-$round.txt"
      xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold \
          -ThresholdPairSim "$payload" -ThresholdGrantSim -ThresholdSeedHousehold "${phone[@]}" $judge 2>&1 |
        while IFS= read -r line; do
          line=${line%$'\r'}
          [[ $line == PAIRSIM* || $line == GRANTSIM* || $line == CALENDARSEED* ]] || continue
          print -r -- "$line" >> "$material/round-$round.txt"
          print -u2 -r -- "$line"
        done
      kill $watchdog 2>/dev/null || true
      lines=$(<"$material/round-$round.txt")
      for _ in {1..40}; do
        (( $(grep -c '^\[link\] GRANT [pf]' "$material/server.txt" || true) > grants_before )) && break
        sleep 0.25
      done
      ended=$(grep '^\[link\] GRANT [pf]' "$material/server.txt" | tail -n +$((grants_before + 1)) | head -1 || true)
      print -u2 -r -- "[grant-sim] the server: ${ended:-no GRANT line}"
      card=$([[ $lines == *"GRANTSIM PASS the card agrees"* ]] && echo pass || echo fail)
      # This round's rows: those after the earlier rounds' GRANT lines.
      rows=$(awk -v n=$grants_before '/^\[link\] GRANT (passed|failed)/ { c++; next } c == n && /^\[link\] GRANT ROW/' "$material/server.txt")
      canary_row=$(print -r -- "$rows" | grep 'grant canary' | sed 's/^.*GRANT ROW //' || true)
      shape_row=$(print -r -- "$rows" | grep 'grant answer' | sed 's/^.*GRANT ROW //' || true)
      leaked=$({ grep -rlF "$canary" "$material" --exclude='round-*.txt' 2>/dev/null || true; } | wc -l | tr -d ' ')
      brief=$(awk -v n=$grants_before '/^\[link\] GRANT (passed|failed)/ { c++; next } c == n && /^\[link\] GRANT BRIEF/' "$material/server.txt" | sed 's/^.*GRANT BRIEF //')
      [[ -n $brief ]] && print -u2 -r -- "[grant-sim] the brief: $brief"
      print -u2 -r -- "[grant-sim] rows: ${shape_row:-no answer-shape row}"
      print -u2 -r -- "[grant-sim]       ${canary_row:-no canary row}"
      print -u2 "[grant-sim]       card agrees: $card; the canary in $leaked of the Mac's files (the run, the link log, the server's lines)"
      case $control in
        none)
          [[ $lines == *"PAIRSIM done"* && $lines != *" FAIL "* && $ended == *"GRANT passed"* && $shape_row == *PASS* && $canary_row == *PASS* && $card == pass && $leaked == 0 ]] ||
            { print -u2 "[grant-sim] FAIL round $round"; failures=$((failures + 1)); }
          ;;
        paste-canary)
          [[ $canary_row == *FAIL* && $ended == *"GRANT failed"* ]] && print -u2 "[grant-sim] the control is caught: the canary row fails" ||
            { print -u2 "[grant-sim] FAIL the pasted canary wasn't caught"; failures=$((failures + 1)); }
          ;;
        misreport)
          [[ $card == fail ]] && print -u2 "[grant-sim] the control is caught: the card row fails" ||
            { print -u2 "[grant-sim] FAIL the misreported outcome wasn't caught"; failures=$((failures + 1)); }
          ;;
      esac
    done
    if (( failures > 0 )); then
      print -u2 "[grant-sim] $failures round(s) failed"
      exit 1
    fi
    print -u2 "[grant-sim] all rounds passed ($control); the server's lines and the runs are in $material"
    ;;
  task-sim)
    # Milestone 8, B1: the iPhone's own tasks, run as Threshold for macOS runs them (the kit's
    # PhoneTask), against threshold-dev link serve --test --enroll --tasks, the household
    # seeded. The app (-ThresholdTaskSim) sends TASK_SIM_COUNT typed tasks back to back (2 with
    # the stand-ins, 1 on oMLX, by default), answers each draw question as the person going on
    # would, sends each ask with one tap and one Face ID (notifyutil, as auth-sim), and checks
    # every card ended completed and, with two, that the second said it waits its turn while
    # the first ran, printing TASKSIM lines. The server runs each on TASK_SIM_ARRANGEMENT (the
    # leader's L·–·I by default), its L oMLX's Clef and Inkling or, with TASK_SIM_LOCAL=scripted,
    # the stand-ins (with TASK_SIM_ARRANGEMENT=L·–·S: a model's run on them stops at the signal as
    # not judged), and prints a "TASK passed|failed" line for each: how it ended, its report's
    # counts, and row 14 on a local executor's own wire with its control. On oMLX, read the
    # shared log for a measured pass first, and shut the Simulator down after.
    # TASK_SIM_JUDGE=scripted uses the phone's scripted judge, for a Simulator without Apple's
    # on-device model. TASK_SIM_ROUTE=flat routes each task on the development site
    # book first (milestone 8, B2); off, the default, runs it on the shop. TASK_SIM_ASKS is the
    # asks instead of the shop's two, a JSON list of {"ask": …} with "ends": "no-site" on one
    # that fits no site (milestone 8, B3), all of them sent unless TASK_SIM_COUNT says fewer;
    # "ends": "judged" on one the local layer's judgment stops, and "pick": true on one whose
    # choice the app answers with its first row (C7's rehearsal). TASK_SIM_HEALTH=1 gives the
    # standing Health grant before pairing, after journal-seed has answered iOS's prompt.
    # TASK_SIM_DRIVE=1 runs the tasks as the Mac drives the iPhone at milestone 8's sitting (B5):
    # one launch pairs, and a second, -ThresholdTaskDrive with no pairing, waits for the link,
    # runs them, and writes its lines to the app's Documents too, which must match its stdout.
    # TASK_SIM_SITES=1 (milestone 9, C2): every development site's first ask instead, each naming
    # its site, on the stand-ins (L·–·S: L scripted and the scripted executor, the kit's walk)
    # and the stand-in router, which picks the site by its name; any choice answered with its
    # first row and any grant with Don't Allow, the task going on without it (a booking's
    # calendar); the journal seeded and the standing
    # Health grant on, for the visits; then the probe's bid, which the test host asks for. Each
    # sheet's and card's words are checked by C1's rule. No oMLX: it isn't measured. About a
    # minute a site. TASK_SIM_SITES_FROM and TASK_SIM_SITES_COUNT run a part of the list (from 1),
    # to fit between other tracks' measured windows. TASK_SIM_BOOK, with TASK_SIM_ROUTE=flat, is a
    # folder of site files the book also takes (A3): a task can reach a site nothing was built with.
    if [[ -n ${TASK_SIM_SITES:-} ]]; then
      TASK_SIM_ASKS=$(/usr/bin/python3 -I - "$repo/Eval" "${TASK_SIM_SITES_FROM:-1}" "${TASK_SIM_SITES_COUNT:-}" <<'PY'
import json, pathlib, sys
eval_ = pathlib.Path(sys.argv[1])
asks = []
for folder in ("scenarios", "originals", "outlined"):
    for path in sorted((eval_ / folder).glob("*.json")):
        scenario = json.loads(path.read_text())
        if scenario.get("asks"):
            asks.append({"ask": f'{scenario["asks"][0]["ask"]} at {scenario["site"]["name"]}', "pick": True, "grant": "deny"})
# The probe's bid last, which the test host asks for (AskOnce.bidTask, word for word).
asks.append({"ask": "Place a bid on the walnut writing desk at Quillmoor Auctions"})
start = int(sys.argv[2]) - 1
count = int(sys.argv[3]) if sys.argv[3] else len(asks)
print(json.dumps(asks[start:start + count]))
PY
) || exit 1
      export TASK_SIM_ASKS
      : ${TASK_SIM_ARRANGEMENT:=L·–·S} ${TASK_SIM_LOCAL:=scripted} ${TASK_SIM_ROUTE:=flat} ${TASK_SIM_HEALTH:=1} ${TASK_SIM_JUDGE:=scripted}
      "$0" journal-seed || { print -u2 "[task-sim] the journal wasn't seeded, for the visits"; exit 1; }
    fi
    device=$(simulator)
    bin=$("$0" host)
    app=$("$0" ios-app simulator)
    material=$cache/task-sim
    rm -rf "$material"
    mkdir -p "$material"
    arrangement=${TASK_SIM_ARRANGEMENT:-L·–·I}
    layer=${TASK_SIM_LOCAL:-omlx}
    count=${TASK_SIM_COUNT:-$([[ $layer == scripted ]] && echo 2 || echo 1)}
    if [[ -n ${TASK_SIM_ASKS:-} ]]; then
      asks=$(/usr/bin/python3 -I -c 'import json,sys; a=json.loads(sys.argv[1]); assert isinstance(a, list) and a and all(isinstance(x, dict) and isinstance(x.get("ask"), str) for x in a); print(len(a))' "$TASK_SIM_ASKS") ||
        { print -u2 "TASK_SIM_ASKS is a JSON list of {\"ask\": …}, with \"ends\": \"no-site\" on one that fits no site"; exit 64; }
      count=${TASK_SIM_COUNT:-$asks}
    fi
    route=${TASK_SIM_ROUTE:-off}
    # The app's wait for the cards, and the watchdog's past it: three minutes a task, 25 at least.
    minutes=$(( count * 3 > 25 ? count * 3 : 25 ))
    judge=()
    [[ ${TASK_SIM_JUDGE:-model} == scripted ]] && judge=(-ThresholdScriptedJudge)
    [[ -n ${TASK_SIM_HEALTH:-} ]] && judge+=(-ThresholdAuthSimHealth)
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    xcrun simctl install "$device" "$app" >&2
    enrol_face_id "$device"
    coproc "$bin" link serve --test --enroll --tasks --task-arrangement "$arrangement" --task-local "$layer" --task-route "$route" ${TASK_SIM_BOOK:+--task-book} ${TASK_SIM_BOOK:+"$TASK_SIM_BOOK"} --out "$material" 2>"$material/server.txt"
    server=$!
    trap 'kill -INT $server 2>/dev/null; wait $server 2>/dev/null' EXIT
    read -r -t 30 -p payload || { print -u2 "No pairing code came from threshold-dev link serve --test --enroll --tasks."; exit 1; }
    print -u2 "[task-sim] $count task(s) on $arrangement, L by $layer"
    # The app waits up to $minutes minutes for the cards (TaskSim.minutes).
    ( sleep $(( minutes * 60 + 60 )); xcrun simctl terminate "$device" moon.Threshold 2>/dev/null ) &
    watchdog=$!
    : > "$material/app.txt"
    relay() {
      while IFS= read -r line; do
        line=${line%$'\r'}
        [[ $line == PAIRSIM* || $line == TASKSIM* ]] || continue
        print -r -- "$line" >> "$material/app.txt"
        print -u2 -r -- "$line"
        case $line in
          "TASKSIM AWAIT "*)
            # Posted again: on a fresh Simulator the first Face ID sheet can come up after 1.5 s
            # (2026-12-15), and a match with nothing waiting is dropped.
            kind=${line#TASKSIM AWAIT }
            ( for wait in 1.5 2.5 4; do sleep $wait; xcrun simctl spawn "$device" notifyutil -p "com.apple.BiometricKit_Sim.pearl.$kind"; done ) &
            ;;
        esac
      done
    }
    drive=task-sim-$$
    if [[ -n ${TASK_SIM_DRIVE:-} ]]; then
      xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold \
          -ThresholdPairSim "$payload" -ThresholdSeedHousehold $judge 2>&1 | relay
      launch=(-ThresholdTaskDrive "$count" $judge)
    else
      launch=(-ThresholdPairSim "$payload" -ThresholdTaskSim "$count" -ThresholdSeedHousehold $judge)
    fi
    SIMCTL_CHILD_THRESHOLD_TASK_SIM_ASKS=${TASK_SIM_ASKS:-} SIMCTL_CHILD_THRESHOLD_TASK_DRIVE_ID=$drive SIMCTL_CHILD_THRESHOLD_TASK_SIM_MINUTES=$minutes \
      xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold $launch 2>&1 | relay
    kill $watchdog 2>/dev/null || true
    lines=$(<"$material/app.txt")
    # The server's side: a TASK line for each task, once its run has written its report.
    for _ in {1..40}; do
      (( $(grep -c '^\[link\] TASK [pf]' "$material/server.txt" || true) >= count )) && break
      sleep 0.25
    done
    grep '^\[link\] TASK [pf]' "$material/server.txt" | while IFS= read -r ended; do print -u2 -r -- "[task-sim] the server: $ended"; done
    passed=$(grep -c '^\[link\] TASK passed' "$material/server.txt" || true)
    failures=0
    [[ $lines == *"PAIRSIM done"* ]] || { print -u2 "[task-sim] FAIL the app didn't finish"; failures=$((failures + 1)); }
    if [[ -n ${TASK_SIM_DRIVE:-} ]]; then
      # The drive's file, as the Mac pulls it from the iPhone: its first line names this launch,
      # its last is done, and it holds the same lines as the app's stdout.
      report="$(xcrun simctl get_app_container "$device" moon.Threshold data)/Documents/task-drive.txt"
      [[ $lines == *"TASKSIM done"* && $(head -1 "$report" 2>/dev/null) == "TASKSIM drive $drive:"* && $(tail -1 "$report") == "TASKSIM done" ]] &&
        diff -q <(grep '^TASKSIM' "$material/app.txt") "$report" >/dev/null ||
        { print -u2 "[task-sim] FAIL the drive's lines in the app's Documents aren't its stdout's, named and ended"; failures=$((failures + 1)); }
    fi
    [[ $lines != *" FAIL "* ]] || failures=$((failures + 1))
    (( passed == count )) || { print -u2 "[task-sim] FAIL $passed of $count run(s) passed every check"; failures=$((failures + 1)); }
    ! grep -qE "row 14 on the executor's wire: (failed|not in the report)" "$material/server.txt" ||
      { print -u2 "[task-sim] FAIL row 14 on the local executor's wire"; failures=$((failures + 1)); }
    # The sitting's read of the cards (milestone 8, B3): each run's card in the app's own
    # cards.json, found by its task's id and checked against its site's records.
    "$bin" phone cards --simulator "$device" --runs "$material" --newest "$count" >&2 ||
      { print -u2 "[task-sim] FAIL the cards in the app's store don't match the runs"; failures=$((failures + 1)); }
    if (( failures > 0 )); then
      print -u2 "[task-sim] $failures check(s) failed; the server's lines and the runs are in $material"
      exit 1
    fi
    print -u2 "[task-sim] all $count task(s) passed on $arrangement; the server's lines and the runs are in $material"
    ;;
  vault-check)
    # The vault's checks (milestone 5, item 1) on a real Keychain: the app, launched with
    # -ThresholdVaultCheck, runs VaultChecks under the checks' own services, prints one
    # VAULTCHECK line each, and exits before the person's vault opens. Nothing asks for Face
    # ID, so an iPhone needs only to be unlocked. Any FAIL, or no closing line, fails the run.
    case ${2:-simulator} in
      simulator)
        device=$(simulator)
        app=$("$0" ios-app simulator)
        xcrun simctl boot "$device" 2>/dev/null || true
        xcrun simctl bootstatus "$device" -b >&2
        xcrun simctl install "$device" "$app" >&2
        ( sleep 120; xcrun simctl terminate "$device" moon.Threshold 2>/dev/null ) &
        watchdog=$!
        lines=$(xcrun simctl launch --console-pty --terminate-running-process "$device" moon.Threshold -ThresholdVaultCheck 2>&1 | grep '^VAULTCHECK' || true)
        kill $watchdog 2>/dev/null || true
        ;;
      device)
        device=${THRESHOLD_DEVICE:?set THRESHOLD_DEVICE to the iPhone (its UDID or name)}
        app=$("$0" ios-app device)
        xcrun devicectl device install app --device "$device" "$app" >&2
        # The app's arguments go after "--", or devicectl reads them as its own options.
        output=$(xcrun devicectl device process launch --console --terminate-existing --device "$device" moon.Threshold -- -ThresholdVaultCheck 2>&1 || true)
        lines=$(print -r -- "$output" | grep '^VAULTCHECK' || true)
        # devicectl's own words, when the app said nothing (a locked phone, say). The app's
        # lines hold no value, and devicectl's hold none of the app's.
        [[ -n $lines ]] || print -u2 -r -- "$output"
        ;;
      *) print -u2 "usage: scripts/build.sh vault-check [simulator|device]"; exit 64 ;;
    esac
    print -u2 -r -- "$lines"
    if [[ $lines != *"VAULTCHECK passed"* || $lines == *"VAULTCHECK FAIL"* ]]; then
      print -u2 "[vault-check] FAIL"
      exit 1
    fi
    print -u2 "[vault-check] all checks passed"
    ;;
  mac-app)
    app_build Threshold-macOS "platform=macOS" Debug
    ;;
  ui-tests)
    # Tasks and cards (work item 7): input, the phone's check, the unreachable Mac, each
    # card state, cancelling, and the cards surviving a relaunch. The vault's editor
    # (milestone 5, item 1). On an iPhone that doesn't fold, so swipes scroll.
    device=$(simulator unfolded)
    xcodebuild test $xcode_pins -project "$repo/Apps/Threshold.xcodeproj" -scheme Threshold-iOS \
      -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$apps_data" \
      -skip-testing:Threshold-iOS-UITests/MomentsShots -skip-testing:Threshold-iOS-UITests/JournalSeedTests >&2
    ;;
  journal-seed)
    # The standing Health grant's synthetic journal (milestone 8, C4): JournalSeedTests allows
    # iOS's Health sheet, and the app writes the demo journal under its own source and reads it
    # back through the broker's source. The seed's line, counts only, comes from the app's
    # container. Simulator Debug builds only; the person's iPhone is seeded at the sitting.
    # Booted first: a test that boots a shut-down Simulator shuts it down again when it ends,
    # before the line can be read from the container.
    device=$(simulator unfolded)
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    xcodebuild test $xcode_pins -project "$repo/Apps/Threshold.xcodeproj" -scheme Threshold-iOS \
      -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$apps_data" \
      -only-testing:Threshold-iOS-UITests/JournalSeedTests >&2
    report="$(xcrun simctl get_app_container "$device" moon.Threshold data)/Documents/journal-seed.txt"
    for _ in {1..30}; do [[ -s $report ]] && break; sleep 1; done
    [[ -s $report ]] || { print -u2 "[journal-seed] no line from the seed"; exit 1; }
    print -u2 -r -- "[journal-seed] $(<"$report")"
    grep -q '^JOURNALSEED wrote' "$report"
    ;;
  journal-delete)
    # The journal's delete (milestone 8, C7; the sitting's last step on the person's iPhone):
    # the app, launched with the argument, deletes Threshold's own samples of the journal's
    # types and reads back none of its own. After journal-seed, whose allowing covers it.
    device=$(simulator unfolded)
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    report="$(xcrun simctl get_app_container "$device" moon.Threshold data)/Documents/journal-delete.txt"
    rm -f "$report"
    xcrun simctl launch --terminate-running-process "$device" moon.Threshold -ThresholdDeleteJournal >/dev/null
    for _ in {1..30}; do [[ -s $report ]] && break; sleep 1; done
    [[ -s $report ]] || { print -u2 "[journal-delete] no line from the delete"; exit 1; }
    print -u2 -r -- "[journal-delete] $(<"$report")"
    grep -q '^JOURNALDELETE removed [0-9]*; read back 0 headaches, 0 nausea, 0 nights' "$report"
    ;;
  strings)
    # The words (milestone 6): exporting the localizations writes the code's strings into the
    # String Catalog, as an Xcode build does; xcodebuild build doesn't. The export itself goes
    # to the cache.
    rm -rf "$cache/xcloc"
    xcodebuild $xcode_pins -exportLocalizations -project "$repo/Apps/Threshold.xcodeproj" -scheme Threshold-iOS \
      -localizationPath "$cache/xcloc" -exportLanguage en -derivedDataPath "$apps_data" >&2
    for catalog in iOS iOSActivity; do
      print -u2 "[strings] $catalog: $(/usr/bin/python3 -c 'import json, sys; d = json.load(open(sys.argv[1]))["strings"]; print(len(d), "strings,", sum(1 for v in d.values() if not v.get("comment")), "without a comment")' "$repo/Apps/$catalog/Localizable.xcstrings")"
    done
    ;;
  moments)
    # The five moments' screens (milestone 6): MomentsShots on an iPhone that doesn't fold, once
    # per pass (MOMENTS_PASSES, "light dark ax" by default: ax is the largest accessibility text
    # size), the Simulator's appearance and text size set for it and put back after. Each
    # screen's screenshot and audit report go to tasks/moments/rebuilt/<pass>/ (never
    # committed). The audit fails a screen in MomentsShots.gated on an issue; MOMENTS_AUDIT=strict
    # gates every screen, and report none. MOMENTS_ONLY="test40Settings test41Vault" shoots
    # those alone, over the pass's earlier screens.
    device=$(simulator unfolded)
    out=$repo/tasks/moments/rebuilt
    results=$cache/moments
    rm -rf "$results"
    mkdir -p "$results"
    xcrun simctl boot "$device" 2>/dev/null || true
    xcrun simctl bootstatus "$device" -b >&2
    destination="platform=iOS Simulator,id=$device"
    xcodebuild build-for-testing $xcode_pins -project "$repo/Apps/Threshold.xcodeproj" -scheme Threshold-iOS \
      -destination "$destination" -derivedDataPath "$apps_data" >&2
    trap 'xcrun simctl ui "$device" appearance light; xcrun simctl ui "$device" content_size large' EXIT
    failed=()
    n=0
    for pass in ${=MOMENTS_PASSES:-light dark ax}; do
      # A pass named twice ("dark dark", to shake out a flake) gets its own result bundle.
      n=$((n + 1))
      run=$pass
      [[ -e "$results/$run.xcresult" ]] && run=$pass-$n
      case $pass in
        light) appearance=light; size=large ;;
        dark)  appearance=dark;  size=large ;;
        ax)    appearance=light; size=accessibility-extra-extra-extra-large ;;
        *) print -u2 "[moments] unknown pass $pass (light, dark or ax)"; exit 64 ;;
      esac
      xcrun simctl ui "$device" appearance $appearance
      xcrun simctl ui "$device" content_size $size
      print -u2 "[moments] $pass"
      only=(-only-testing:Threshold-iOS-UITests/MomentsShots)
      [[ -n ${MOMENTS_ONLY:-} ]] && only=(${${=MOMENTS_ONLY}/#/-only-testing:Threshold-iOS-UITests/MomentsShots/})
      TEST_RUNNER_MOMENTS_AUDIT=${MOMENTS_AUDIT:-gated} TEST_RUNNER_MOMENTS_PASS=$pass xcodebuild test-without-building \
        -project "$repo/Apps/Threshold.xcodeproj" -scheme Threshold-iOS -destination "$destination" \
        -derivedDataPath "$apps_data" $only \
        -resultBundlePath "$results/$run.xcresult" >"$results/$run.log" 2>&1 || failed+=($run)
      [[ -z ${MOMENTS_ONLY:-} ]] && rm -rf "$out/$pass"
      mkdir -p "$out/$pass"
      xcrun xcresulttool export attachments --path "$results/$run.xcresult" --output-path "$results/$run" >/dev/null
      # The manifest names each exported file; each goes out under its attachment's own name.
      /usr/bin/python3 - "$results/$run" "$out/$pass" "$repo/Apps/iOSUITests/MomentsShots.swift" <<'PY' || failed+=($run)
import json, os, re, shutil, sys
source, target, tests = sys.argv[1:]
shot = set()
for test in json.load(open(os.path.join(source, "manifest.json"))):
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        exported = attachment["exportedFileName"]
        stem = re.sub(r"_\d+_[0-9A-F-]{36}$", "", os.path.splitext(name)[0])
        # Only the screens' own: XCTest adds its records of a failure.
        if not re.match(r"^\d{2,3}-", stem): continue
        shutil.copy(os.path.join(source, exported), os.path.join(target, stem + os.path.splitext(exported)[1]))
        shot.add(re.search(r"\w+(?=\(\)$|$)", test.get("testIdentifier", "")).group())
# A screen's test that passed and shot nothing never ran its body: the Simulator failed the app's
# launch in setUp, which lets that one failure through (milestone 9, turn e).
passed = set(re.findall(r"^Test Case '-\[\S+ (test\d\d\w+)\]' passed", open(source + ".log").read(), re.M))
bodies = re.split(r"\n    func (test\d\d\w+)\(\)", open(tests).read())
shooting = {name for name, body in zip(bodies[1::2], bodies[2::2]) if "shoot(" in body.split("\n    }\n")[0]}
if passed & shooting - shot:
    print("[moments] passed without a screen: " + ", ".join(sorted(passed & shooting - shot)), file=sys.stderr)
    sys.exit(1)
PY
      # A report ends without a newline, so the files are read one by one: run together, two
      # "no issues" became one line, counted as an issue (milestone 7, A9). A passed control
      # (the edges', milestone 8) is neither an issue nor a warning.
      issues=$(grep -h -v -e '^no issues$' -e '^warning, ' -e '^control, ' "$out/$pass"/*-audit.txt 2>/dev/null | grep -c . || true)
      warnings=$(grep -h '^warning, ' "$out/$pass"/*-audit.txt 2>/dev/null | grep -c . || true)
      # The edges' control writes one line for each row: passed or failed in full view, or not
      # audited there (not found, or not clear of the edges), which fails the screen.
      passed=$(grep -h '^control, passed: ' "$out/$pass"/*-audit.txt 2>/dev/null | grep -c . || true)
      failed_rows=$(grep -h "^the edge's control failed in full view" "$out/$pass"/*-audit.txt 2>/dev/null | grep -c . || true)
      unproven=$(grep -h "^the edge's control: " "$out/$pass"/*-audit.txt 2>/dev/null | grep -c . || true)
      print -u2 "[moments] $run: $(ls "$out/$pass"/*.png 2>/dev/null | wc -l | tr -d ' ') screens, $issues audit issue(s) and $warnings warning(s); the edges' control audited $(( passed + failed_rows )) row(s) in full view, $passed passed, and $unproven unaudited; the log is $results/$run.log"
    done
    if (( ${#failed} > 0 )); then
      print -u2 "[moments] FAIL in: ${failed[*]}"
      exit 1
    fi
    print -u2 "[moments] done: $out"
    ;;
  ios-app)
    case ${2:-simulator} in
      simulator) app_build Threshold-iOS "generic/platform=iOS Simulator" Debug-iphonesimulator ;;
      device)    app_build Threshold-iOS "generic/platform=iOS" Debug-iphoneos ;;
      *) print -u2 "usage: scripts/build.sh ios-app [simulator|device]"; exit 64 ;;
    esac
    ;;
  *)
    print -u2 "usage: scripts/build.sh host|guest|ios-tests|link-sim|pair-sim|auth-sim|grant-sim|ui-tests|journal-seed|journal-delete|moments|strings|vault-check|mac-app|ios-app [simulator|device]"
    exit 64
    ;;
esac
