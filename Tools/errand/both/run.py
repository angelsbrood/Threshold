"""Runs eight errands that are used up with Claude, each once with stand-ins and once with labels: run.py TOOL OUT UNTIL [-n]
  TOOL   the built tool, from Tools/errand/build.zsh
  OUT    a new folder for the runs: 01-standins, 01-labels and so on; what has a folder in it isn't run again, whatever became of it
  UNTIL  where milestone 10's ledger may stand at the end. Nothing is asked beyond it
  -n     only say which are drawn and how the ledger stands
LOCALLY: what a run goes through for the local models and the Mac. Empty for nothing.
The first way of a pair alternates. A pair begins only where both of its runs still fit under the line, so that neither way has one more."""
import hashlib, json, os, random, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.expanduser("~/Library/Application Support/Threshold")
CAP, SEED = 12, 20261230
SETS = ["rehearsal-m9-frozen", "rehearsal-m9-third-settled", "rehearsal-m9-fourth-settled", "rehearsal-m9-second-settled"]

def said(words): print(time.strftime("%H:%M"), words, flush=True)

def stands():
    """How many requests the ledger holds for milestone 10, whoever made them."""
    with open(root + "/claude-use.jsonl") as ledger: return sum(json.loads(line).get("milestone") == 10 for line in ledger if line.strip())

def scenes(ask):
    site = ask.rsplit("-", 1)[0]
    return next(f"{root}/{one}/scenarios" for one in SETS if os.path.exists(f"{root}/{one}/scenarios/{site}.json"))

tool, out, until = sys.argv[1], sys.argv[2], int(sys.argv[3])
twelve = json.load(open(here + "/../twelve/twelve.json"))["drawn"]
fifteen = json.load(open(root + "/runs/m10-fifteen-7c0514a8/order.json"))["drawn"]
drawn = random.Random(SEED).sample(sorted(twelve + fifteen), 8)
order = json.dumps({"drawn": drawn})
print("eight of", len(twelve + fifteen), "in the order", hashlib.sha256(order.encode()).hexdigest()[:16])
if "-n" in sys.argv:
    print("\n".join(drawn))
    sys.exit(f"the ledger stands at {stands()}, and may stand at {until}")
os.makedirs(out, exist_ok=True)
if not os.path.exists(out + "/order.json"): open(out + "/order.json", "w").write(order)
for number, ask in enumerate(drawn, 1):
    ways = ["standins", "labels"] if number % 2 else ["labels", "standins"]
    records = {way: f"{out}/{number:02}-{way}" for way in ways}
    if not any(map(os.path.exists, records.values())) and until - stands() < 2 * CAP: sys.exit(f"pair {number} doesn't fit under the line any more")
    for way, record in records.items():
        if os.path.exists(record):
            print(number, way, "has been run")
            continue
        said(f"{number} {way}")
        command = os.environ.get("LOCALLY", "").split() + [tool, "run", ask, "--scenes", scenes(ask), "--vault", "--local", "both", "--cap", str(CAP), "--until", str(until), "--out", record]
        if way == "labels": command.append("--labels")
        with open(record + ".log", "w") as log: subprocess.run(command, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
        said(f"{number} {way} ended, the ledger stands at {stands()}")
        if not os.path.exists(record + "/claude/001-asked.txt"): sys.exit(f"stopped after {number} {way}: Claude was asked nothing")
        if subprocess.run([sys.executable, "-I", here + "/../fifteen/outsider.py", record]).returncode: sys.exit(f"stopped after {number} {way}: something of this Mac's own went out")
        with open(record + ".leaks", "w") as leaks: subprocess.run([tool, "leaks", record, "--ask", ask, "--scenes", scenes(ask)], stdout=leaks, stderr=subprocess.STDOUT)
