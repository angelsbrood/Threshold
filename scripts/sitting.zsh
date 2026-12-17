#!/bin/zsh
# The driven sitting (milestone 9, C4; it replaces milestone 8's m8-sitting.zsh): Threshold on the iPhone, driven from
# this Mac, the person only looking at the iPhone for each Face ID. One step at a time:
#   sitting.zsh prepare            both apps from origin/main: the iPhone's installed, the Mac's restarted (its login item)
#   sitting.zsh seed               the synthetic household on the iPhone again (Debug builds; nothing the person wrote)
#   sitting.zsh drive <asks.json>  the asks in one launch of Threshold on the iPhone (-ThresholdTaskDrive): a JSON list,
#                                  each {"ask": …}, with "ends" the ending it expects ("completed" when none, "answered",
#                                  or a stop's name such as "judged" or "no-site") and "pick": true to answer a choice's
#                                  sheet with its first row. Prints the phone's lines as they come (FACE ID NOW for each
#                                  release), waits for each run's recorded ending (ending.json), then reads them with
#                                  `threshold-dev phone sitting`; exits 1 on any FAIL, the phone's or the Mac's
#   sitting.zsh cards [N]          `threshold-dev phone cards` on the newest N phone runs (default 3)
#   sitting.zsh scan               `threshold-dev phone scan` on the iPhone
#   sitting.zsh set <key> <value>  one of the Mac app's switches (TaskProvider, TaskLocal, TaskMaxSteps, …)
#   sitting.zsh restore            every switch unset again
# Endings are never read from a report's words: the Mac's run records its own (ending.json), and the phone's card its own.
# THRESHOLD_DEVICE names the iPhone (its UDID or name, from `xcrun devicectl list devices`). THRESHOLD_SITTING_LOG, if
# set, is a log each step's result line is appended to. THRESHOLD_DEVICECTL, if set, runs in devicectl's place (the
# script's test, scripts/sitting-test.zsh); THRESHOLD_RUNS, THRESHOLD_CACHE and THRESHOLD_DEV move the runs folder, the
# build cache and threshold-dev. Never prints a value or a key.
set -u
SELF=${0:A}
W=${0:A:h:h}
D=moon.Threshold.mac
RUNS=${THRESHOLD_RUNS:-"$HOME/Library/Application Support/Threshold/runs"}
CACHE=${THRESHOLD_CACHE:-$HOME/Library/Caches/threshold-sitting}
DEV=${THRESHOLD_DEV:-$CACHE/spm/threshold-dev/out/Products/Debug/threshold-dev}
SWITCHES=(TaskArrangement TaskProvider TaskLocal TaskSplit TaskListing TaskRoute TaskMaxSteps)
# How long a launch's asks may take, all of them: a local agent's run takes minutes.
MINUTES=${THRESHOLD_SITTING_MINUTES:-27}
post() {
  [[ -n ${THRESHOLD_SITTING_LOG:-} ]] && print -r -- "- $(date +%H:%M) Sitting: $*" >> "$THRESHOLD_SITTING_LOG"
  print -r -- "$*"
}
dctl() { if [[ -n ${THRESHOLD_DEVICECTL:-} ]]; then "$THRESHOLD_DEVICECTL" "$@"; else xcrun devicectl "$@"; fi }
TMP=$(mktemp -d -t sitting); trap 'rm -rf $TMP' EXIT

# One driven launch: Threshold on the iPhone, launched with -ThresholdTaskDrive and the asks in its environment, waits
# for its link to this Mac's app, sends each ask, answers the draw's questions and any pick as task-sim does, and raises
# Face ID for each release. Its TASKSIM lines (counts only) come from Documents/task-drive.txt, whose first line names
# this launch, so an earlier launch's file is never read. Then each run's recorded ending, against its ask's.
drive() {
  : ${THRESHOLD_DEVICE:?set THRESHOLD_DEVICE to the iPhone}
  local file=${1:?give the asks, a JSON file} id="drive-$(date +%H%M%S)" n env mark seen=0 line f=$TMP/task-drive.txt ended
  local -a got runs fails
  [[ -r $file ]] || { print -u2 "no asks at $file"; return 64; }
  n=$(python3 -I -c 'import json,sys
a = json.load(open(sys.argv[1]))
assert isinstance(a, list) and a and all(isinstance(x, dict) and isinstance(x.get("ask"), str) for x in a)
print(len(a))' "$file" 2>/dev/null) || { print -u2 "the asks aren't a JSON list of {\"ask\": …}"; return 64; }
  env=$(python3 -I -c 'import json,sys
print(json.dumps({"THRESHOLD_TASK_SIM_ASKS": json.dumps(json.load(open(sys.argv[1]))), "THRESHOLD_TASK_DRIVE_ID": sys.argv[2]}))' "$file" "$id")
  mark=$TMP/$id.mark; : > $mark
  dctl device process launch --device "$THRESHOLD_DEVICE" --terminate-existing --environment-variables "$env" \
    moon.Threshold -- -ThresholdTaskDrive $n >/dev/null || { post "drive: FAIL Threshold didn't launch on the iPhone (is it unlocked?)"; return 1; }
  print -r -- "drive: $n ask(s) on the iPhone. Keep Threshold open and the iPhone unlocked; look at it at each FACE ID NOW."
  local deadline=$((SECONDS + MINUTES * 60))
  while (( SECONDS < deadline )); do
    rm -f $f
    dctl device copy from --device "$THRESHOLD_DEVICE" --domain-type appDataContainer --domain-identifier moon.Threshold \
      --source Documents/task-drive.txt --destination $f >/dev/null 2>&1
    if [[ -s $f && $(head -1 $f) == "TASKSIM drive $id:"* ]]; then
      got=("${(@f)$(<$f)}")
      [[ -n $(tail -c1 $f) ]] && got[-1]=()   # a line still being written waits for the next pull
      for line in "${(@)got[seen+1,-1]}"; do
        print -r -- "$line"
        [[ $line == "TASKSIM Face ID now: "* ]] && print -r -- $'\a'">>> FACE ID NOW on the iPhone (${line#TASKSIM Face ID now: }) <<<"
      done
      seen=${#got}
      [[ ${got[-1]:-} == "TASKSIM done" ]] && break
    fi
    sleep ${THRESHOLD_SITTING_POLL:-2}
  done
  [[ ${got[-1]:-} == "TASKSIM done" ]] || { post "drive: FAIL no last line from the iPhone in $MINUTES min"; return 1; }
  # Each run records its ending as it ends: wait for this launch's.
  for i in {1..60}; do
    runs=(${(f)"$(find "$RUNS" -maxdepth 2 -path '*-phone-*' -name ending.json -newer $mark 2>/dev/null)"})
    (( ${#runs} >= n )) && break
    sleep ${THRESHOLD_SITTING_POLL:-2}
  done
  ended=${#runs}
  fails=(${(M)got:#TASKSIM FAIL *})
  local verdict=$TMP/$id.verdict
  "$DEV" phone sitting --asks "$file" --device "$THRESHOLD_DEVICE" --runs "$RUNS" > $verdict 2>&1
  local code=$?
  cat $verdict
  post "drive: $n ask(s), $ended recorded ending(s); the iPhone's checks $(print -rl -- $got | grep -c '^TASKSIM PASS ') PASS, ${#fails} FAIL; the Mac's: $(tail -1 $verdict | sed 's/^\[sitting\] //')"
  if (( ${#fails} > 0 || code != 0 || ended < n )); then
    print -u2 -r -- "!!! drive FAILED: ${#fails} FAIL on the iPhone, the Mac's read exited $code, $ended of $n endings"
    return 1
  fi
  print -r -- "drive: passed"
}

case ${1:-} in
  prepare)
    : ${THRESHOLD_DEVICE:?set THRESHOLD_DEVICE to the iPhone}
    git -C $W fetch -q origin
    [[ $(git -C $W rev-parse HEAD) == $(git -C $W rev-parse origin/main) ]] || { print -u2 "the checkout isn't at origin/main: fast-forward it first"; exit 1; }
    [[ -z $(git -C $W status --short --untracked-files=no) ]] || { print -u2 "the checkout has changes"; exit 1; }
    c=$(git -C $W log -1 --format=%h)
    cd $W
    # The default caches for the Mac app: it goes where its login item points.
    mac=$(scripts/build.sh mac-app) || exit 1
    THRESHOLD_CACHE=$CACHE scripts/build.sh host >/dev/null || exit 1
    ios=$(scripts/build.sh ios-app device) || exit 1
    dctl device install app --device "$THRESHOLD_DEVICE" "$ios" || exit 1
    osascript -e "tell application id \"$D\" to quit" 2>/dev/null
    for i in {1..30}; do pgrep -f "$mac/Contents/MacOS" >/dev/null || break; sleep 1; done
    pgrep -f "$mac/Contents/MacOS" >/dev/null && { print -u2 "the Mac app didn't quit in 30 s: quit it from its menu, then prepare again"; exit 1; }
    for k in $SWITCHES; do
      defaults read $D $k >/dev/null 2>&1 && { print -u2 "the switch $k is set: restore first"; exit 1; }
    done
    open "$mac"
    post "both apps at $c: the iPhone's installed, the Mac's restarted. Open Threshold on the iPhone and it should link."
    ;;
  seed)
    : ${THRESHOLD_DEVICE:?set THRESHOLD_DEVICE to the iPhone}
    dctl device process launch --device "$THRESHOLD_DEVICE" --terminate-existing moon.Threshold -- -ThresholdSeedHousehold >/dev/null || exit 1
    post "the synthetic household seeded again on the iPhone"
    ;;
  drive)
    drive "${2:-}" || exit $?
    ;;
  cards)
    : ${THRESHOLD_DEVICE:?set THRESHOLD_DEVICE to the iPhone}
    "$DEV" phone cards --device "$THRESHOLD_DEVICE" --newest ${2:-3} --runs "$RUNS"
    ;;
  scan)
    : ${THRESHOLD_DEVICE:?set THRESHOLD_DEVICE to the iPhone}
    "$DEV" phone scan --device "$THRESHOLD_DEVICE" 2>&1 | tail -3
    ;;
  set)
    [[ ${SWITCHES[(Ie)${2:-}]} -gt 0 && -n ${3:-} ]] || { print -u2 "set one of: $SWITCHES, to a value"; exit 64; }
    if [[ $3 == <-> ]]; then defaults write $D $2 -int $3; else defaults write $D $2 -string $3; fi
    post "the switch $2 set"
    ;;
  restore)
    for k in $SWITCHES; do defaults delete $D $k 2>/dev/null; done
    post "every switch is unset again."
    ;;
  *) sed -n 2,21p $SELF; exit 64 ;;
esac
