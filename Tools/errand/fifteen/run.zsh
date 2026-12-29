#!/bin/zsh
# Runs the fifteen errands nobody here has seen with Claude on the real key, once each: run.zsh TOOL OUT UNTIL [-n]
#   TOOL   the built tool, from Tools/errand/build.zsh
#   OUT    a new folder for the runs; an errand that has a folder in it isn't run again, whatever became of it
#   UNTIL  where milestone 10's ledger may stand at the end. Nothing is asked beyond it
#   -n     only say how many would be run
# LOCALLY: what a run goes through for the local models and the Mac, such as "python3 -I model.py -- slot.zsh". Empty for nothing.
# It says nothing of them but a number from 1 to 15, by the order below: no id, no site and no words. Those are in OUT, which stays shut
# until the last has run.
emulate -L zsh; set -u
tool=${1:?the tool}; out=${2:?a folder}; until=${3:?where the ledger may stand}; dry=${4:-}
list="$HOME/Library/Caches/threshold-m9r/unseen2/manifest.json"; root="$HOME/Library/Application Support/Threshold"; set="$root/rehearsal-m9-second-settled"
[[ $(shasum -a 256 $set/SHA256SUMS) == 8b195ea86694* ]] && (cd $set && shasum -c --status SHA256SUMS) || { print "the set isn't the one that was frozen"; exit 1 }
order=$(/usr/bin/python3 -I -c '
import json, random, sys
ids = sorted(a["id"] for a in json.load(open(sys.argv[1]))["asks"] if a["folder"] == "rehearsal-m9-second-settled")
random.Random(20261229).shuffle(ids); print(json.dumps({"drawn": ids}))' $list) || { print "the list can't be read"; exit 1 }
ids=(${(f)"$(/usr/bin/python3 -I -c 'import json, sys; print(*json.loads(sys.argv[1])["drawn"], sep="\n")' $order)"})
(( $#ids == 15 )) || { print "not fifteen: $#ids"; exit 1 }
print "fifteen, in the order $(print -rn -- $order | shasum -a 256 | cut -c1-16)"
# How many requests the ledger holds for milestone 10.
stands() { /usr/bin/python3 -I -c 'import json, sys; print(sum(json.loads(l).get("milestone") == 10 for l in open(sys.argv[1]) if l.strip()))' $root/claude-use.jsonl }
[[ $dry == -n ]] && { print "the ledger stands at $(stands), and may stand at $until"; exit 0 }
mkdir -p $out; [[ -e $out/order.json ]] || print -r -- $order > $out/order.json
for n in {1..15}; do
  its=fifteen-${(l:2::0:)n}
  [[ -e $out/$its ]] && { print "$n has been run"; continue }
  left=$(( until - $(stands) )); (( left > 0 )) || { print "the ledger is at its line before $n"; exit 4 }
  print "$(date '+%H:%M') $n"
  ${=LOCALLY:-} $tool run @$out/order.json:$n --scenes $set/scenarios --vault --local both --cap $(( left < 15 ? left : 15 )) --until $until --out $out/$its > $out/$its.log 2>&1 < /dev/null
  # Never how it went: only that it ran.
  print "$(date '+%H:%M') $n ended, the ledger stands at $(stands)"
  [[ -e $out/$its/claude/001-asked.txt ]] || { print "stopped after $n: Claude was asked nothing"; exit 6 }
  /usr/bin/python3 -I ${0:A:h}/outsider.py $out/$its || { print "stopped after $n: exit $?"; exit 5 }
  # A leak out of the invented household is counted at the end and stops nothing (frozen.txt, the change after 3).
  $tool leaks $out/$its --ask @$out/order.json:$n --scenes $set/scenarios > $out/$its.leaks 2>&1 || true
done
