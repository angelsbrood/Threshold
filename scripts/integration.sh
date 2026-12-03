#!/bin/zsh
# Milestone 1's integration run: the definition of done's command for each provider,
# five consecutive runs each, each in a fresh clean room.
#
#   scripts/integration.sh            both providers, openai then claude
#   scripts/integration.sh claude     only the providers named
#
# Builds threshold-dev first. Each provider's runs and their summary go in one folder in
# Application Support/Threshold/runs. Exits non-zero unless every provider passed.
# While OpenAI is stubbed (no ChatGPT account), its leg is refused and the script exits 1:
# the definition of done isn't met for OpenAI yet.
set -uo pipefail

repo=${0:A:h:h}
task="Find a plain white t-shirt in size M, add it to the cart, and go to checkout."
runs=5
providers=(${@:-openai claude})

bin=$("$repo/scripts/build.sh" host) || exit 1
stamp=$(date -u +%Y-%m-%dT%H-%M-%SZ)
root="$HOME/Library/Application Support/Threshold/runs"
results=()
failed=0
for provider in $providers; do
  out="$root/$stamp-integration-$provider"
  print "[integration] $provider: $runs consecutive runs in $out"
  if "$bin" run --provider "$provider" --task "$task" --repeat $runs --out "$out"; then
    results+=("$provider: passed, $runs of $runs consecutive runs ($out/summary.txt)")
  else
    results+=("$provider: FAILED (see its output above)")
    failed=1
  fi
done

print ""
for line in $results; do print "[integration] $line"; done
exit $failed
