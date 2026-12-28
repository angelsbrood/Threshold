#!/bin/zsh
# How many lines milestone 10's core has, by target. More than 10,000 fails: then the person decides.
set -euo pipefail
sources=${0:A:h:h}/Core/Sources
total=0
for target in $sources/*(/); do
  lines=$(find "$target" -name '*.swift' -print0 | xargs -0 cat | wc -l)
  print -r -- "${(l:6:)$((lines))} ${target:t}"
  total=$((total + lines))
done
print -r -- "${(l:6:)total} of 10000"
(( total <= 10000 ))
