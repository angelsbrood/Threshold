#!/bin/zsh
# The sitting script's test (milestone 9, C4): scripts/sitting.zsh drive against a fake devicectl, on real runs' records.
# The fixtures in scripts/sitting-test/ are real runs' records, each its report.txt (its folder's paths written <run>)
# and the ending.json it wrote: a phone run the route stopped at no site, a phone run that completed (the stand-ins, a
# cinema's pick and release, on a Simulator), and a Mac run the stand-ins' count check stopped at the signal (one item
# too many, judged); cards.json is what the Simulator's phone kept, and the judged run's card as the phone keeps one.
# The fake stands in for the iPhone: it takes the launch, writes the runs into a fresh runs folder as the Mac would, and
# serves the drive's lines and the cards. Each case says what the drive must do; the last are its controls.
# THRESHOLD_DEV is the threshold-dev to read the runs with (built with `scripts/build.sh host`). Exits 1 on any miss.
set -u
HERE=${0:A:h}
FIX=$HERE/sitting-test
: ${THRESHOLD_DEV:?set THRESHOLD_DEV to a threshold-dev built from this tree}
T=$(mktemp -d -t sitting-test); trap 'rm -rf $T' EXIT
FAKE=$T/devicectl
cat > $FAKE <<'EOF'
#!/bin/zsh
# A stand-in for devicectl: the launch writes the runs (FAKE_RUNS, fixtures' names) as the Mac would, and the copies
# serve the drive's lines (FAKE_LINES, after the first line, which names the launch FAKE_ID or the launch's own) and
# the phone's cards.
set -u
case "$1 $2" in
  "device process")
    json=${@[${@[(i)--environment-variables]}+1]}
    /usr/bin/python3 -I -c 'import json,sys; print(json.loads(sys.argv[1])["THRESHOLD_TASK_DRIVE_ID"])' "$json" > $FAKE_STATE/id
    print -r -- "$json" > $FAKE_STATE/env
    i=0
    for run in ${(s: :)FAKE_RUNS}; do
      i=$((i + 1))
      cp -R "$FAKE_FIXTURES/$run" "$THRESHOLD_RUNS/2026-12-16T00-00-0${i}Z-phone-L.-.S"
    done
    ;;
  "device copy")
    src=${@[${@[(i)--source]}+1]}
    dst=${@[${@[(i)--destination]}+1]}
    case $src in
      Documents/task-drive.txt)
        { print -r -- "TASKSIM drive ${FAKE_ID:-$(<$FAKE_STATE/id)}: started"; print -r -- "$FAKE_LINES"; print -r -- "TASKSIM done"; } > $dst ;;
      "Library/Application Support/cards.json") cp "$FAKE_FIXTURES/cards.json" $dst ;;
      *) exit 1 ;;
    esac
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x $FAKE

misses=0
# case <name> <expected exit> <runs> <asks JSON> [lines] [launch id]: one drive, and what it must do.
case_() {
  local name=$1 want=$2 runs=$3 asks=$4 lines=${5:-"TASKSIM PASS sent 2 task(s)
TASKSIM Face ID now: task 2
TASKSIM PASS task 2: Send with Face ID"} id=${6:-}
  local dir=$T/$name
  mkdir -p $dir/runs $dir/state
  print -r -- "$asks" > $dir/asks.json
  THRESHOLD_DEVICE=fake-iphone THRESHOLD_DEVICECTL=$FAKE THRESHOLD_RUNS=$dir/runs THRESHOLD_DEV=$THRESHOLD_DEV \
    THRESHOLD_SITTING_POLL=0.05 THRESHOLD_SITTING_MINUTES=0.1 \
    FAKE_STATE=$dir/state FAKE_FIXTURES=$FIX FAKE_RUNS=$runs FAKE_LINES=$lines FAKE_ID=$id \
    zsh $HERE/sitting.zsh drive $dir/asks.json > $dir/out.txt 2>&1
  local got=$?
  if [[ $got == $want ]]; then
    print -r -- "PASS $name: exit $got"
  else
    print -r -- "FAIL $name: exit $got, $want expected"; sed 's/^/    /' $dir/out.txt; misses=$((misses + 1))
  fi
}
out() { print -r -- $T/$1/out.txt; }
check() { if grep -qF -- "$2" "$(out $1)"; then print -r -- "PASS $1: $3"; else print -r -- "FAIL $1: $3"; misses=$((misses + 1)); fi; }

judged='{"ask": "Buy a plain white t-shirt, size M", "ends": "judged"}'
nosite='{"ask": "Renew my passport for me.", "ends": "no-site"}'
completed='{"ask": "My wife and I want to see a movie tonight at Ostlemere Cinemas.", "pick": true}'
# Each run ends as its ask expects, read from its recorded ending: a stop at no site, then a release that completed,
# checked against its site's records too.
case_ passes 0 "no-site completed" "[$nosite, $completed]"
check passes ">>> FACE ID NOW on the iPhone (task 2) <<<" "the Face ID line is called out"
check passes "[sitting]    PASS the run ended refused, no-site, as its ask expects (no-site)" "the no-site run is read from its ending"
check passes "[sitting]    PASS the run ended completed, as its ask expects (completed)" "the completed run is read from its ending"
check passes "[sitting]    PASS the card ended completed, as the run did" "the phone's card ended as the run did"
check passes "[sitting] every check passed" "the Mac's read passed"
check passes "drive: passed" "the drive passed"
# The judgment's stop at the signal, as its ask expects.
case_ judged 0 "judged" "[$judged]" "TASKSIM PASS task 1: the card ended refused, judged"
check judged "[sitting]    PASS the run ended refused, judged, as its ask expects (judged)" "the judged run is read from its ending"
# The judged run, expected to complete: its ending fails, and so does the drive.
case_ expects-completed 1 "judged" '[{"ask": "Buy a plain white t-shirt, size M"}]' "TASKSIM PASS task 1"
check expects-completed "[sitting]    FAIL the run ended refused, judged, as its ask expects (completed)" "a judged run expected to complete fails"
# The completed run, expected to stop at no site.
case_ expects-no-site 1 "no-site completed" "[$nosite, {\"ask\": \"Get tickets\", \"ends\": \"no-site\"}]"
check expects-no-site "[sitting]    FAIL the run ended completed, as its ask expects (no-site)" "a completed run expected to stop fails"
# The phone's own check failed.
case_ phone-fails 1 "no-site completed" "[$nosite, $completed]" "TASKSIM FAIL task 2: the card ended failed"
check phone-fails "1 FAIL on the iPhone" "the phone's failed check fails the drive"
# One ask's run never recorded an ending.
case_ ending-missing 1 "no-site" "[$nosite, $completed]"
check ending-missing "1 of 2 endings" "a run with no recorded ending fails the drive"
# Control: an earlier launch's lines are never read, so the drive waits and fails.
case_ another-launch 1 "no-site completed" "[$nosite, $completed]" "" "drive-000000"
check another-launch "drive: FAIL no last line from the iPhone" "another launch's file isn't read"
print -r -- "$((misses == 0 ? 0 : misses)) miss(es)"
(( misses == 0 ))
