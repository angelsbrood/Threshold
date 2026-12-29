#!/bin/zsh
# Runs the twelve drawn errands with Claude on the real key, once each, in the order they were drawn: run.zsh TOOL OUT UNTIL [-n]
#   TOOL   the built tool, from Tools/errand/build.zsh
#   OUT    a new folder for the runs; an errand that has a folder in it isn't run again, whatever became of it
#   UNTIL  where milestone 10's ledger may stand at the end. Nothing is asked beyond it
#   -n     only say what would be run
# LOCALLY: what a run goes through for the local models and the Mac, such as "python3 -I model.py -- slot.zsh". Empty for nothing.
emulate -L zsh; set -u
here=${0:A:h}; tool=${1:?the tool}; out=${2:?a folder}; until=${3:?where the ledger may stand}; dry=${4:-}
sets="$HOME/Library/Application Support/Threshold"
drawn=("${(@f)$(/usr/bin/python3 -I -c 'import json, sys; print(*json.load(open(sys.argv[1]))["drawn"], sep="\n")' $here/twelve.json)}")
(( $#drawn == 12 )) || { print "not twelve: $#drawn"; exit 1 }
mkdir -p $out
for id in $drawn; do
  site=${id%-a[0-9]*}; scenes=("$sets"/rehearsal-m9-{frozen,third-settled,fourth-settled}/scenarios/$site.json(N))
  (( $#scenes == 1 )) || { print "$id: its site stands in $#scenes places"; exit 1 }
  [[ -e $out/$id ]] && { print "$id has been run"; continue }
  command=(${=LOCALLY:-} $tool run $id --scenes ${scenes[1]:h} --vault --local both --cap 15 --until $until --out $out/$id)
  [[ $dry == -n ]] && { print -r -- ${(q-)command}; continue }
  print "$(date '+%H:%M') $id"
  $command > $out/$id.log 2>&1 < /dev/null
  # Never how it went: only that it ran, and whether anything was where it mustn't be. Then nothing more is run.
  print "$(date '+%H:%M') $id ended"
  $tool leaks $out/$id --scenes ${scenes[1]:h} || { print "stopped after $id: exit $?"; exit 3 }
done
