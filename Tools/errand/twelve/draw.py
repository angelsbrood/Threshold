#!/usr/bin/env python3
"""Draws the twelve errands of milestone 10's step 4 from the 50 the old core was measured on. draw.py MANIFEST [ID=WHY ...]

All 50 are put in one order by a fixed seed. The twelve are the first ones in it that nobody of the new core tuned on. So whatever is left out,
the others keep their order, and leaving one out can't be used to choose another. The manifest is that round's own list of its errands."""
import json, random, sys
from pathlib import Path

SEED, MANY = 20261228, 12
# One the old core never ran in that round, so it has no number to stand beside.
UNMEASURED = {"kestrelrow-ballots-a1": "not run by the old core in that round"}

everything = sorted(ask["id"] for ask in json.loads(Path(sys.argv[1]).read_text())["asks"])
out = UNMEASURED | dict(pair.split("=", 1) for pair in sys.argv[2:])
unknown = [ask for ask in out if ask not in everything]
if unknown: sys.exit(f"not among them: {unknown}")
order = [ask for ask in everything if ask not in UNMEASURED]
assert len(order) == 50
random.Random(SEED).shuffle(order)
drawn = [ask for ask in order if ask not in out][:MANY]
(Path(__file__).parent / "twelve.json").write_text(json.dumps({"seed": SEED, "how": "random.Random(seed).shuffle(sorted ids); the first 12 that aren't out", "out": out, "drawn": drawn, "order": order}, indent=1) + "\n")
print(*drawn, sep="\n")
