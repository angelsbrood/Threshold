"""Whether anything of this Mac or of whoever uses it is in what one errand sent out: outsider.py RECORD. The households are invented, so
what's theirs is counted elsewhere. Says only yes or no, never what it found. Exit 5 where there's something."""
import glob, os, pwd, re, socket, subprocess, sys

def said(*command):
    try: return subprocess.run(command, capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.TimeoutExpired): return ""

me = pwd.getpwuid(os.getuid())
own = {me.pw_name, me.pw_gecos, me.pw_dir, "/Users/", socket.gethostname(), said("scutil", "--get", "LocalHostName"), said("scutil", "--get", "ComputerName"),
       said("git", "config", "user.name"), said("git", "config", "user.email")}
own |= {address for address in re.findall(r"inet6? ([0-9a-f.:]+)", said("ifconfig")) if not address.startswith(("127.", "::1", "fe80", "192.168.64", "192.168.65"))}
own = {word for word in own if len(word) > 3}
sent = sorted(glob.glob(glob.escape(sys.argv[1]) + "/claude/*-asked.*") + glob.glob(glob.escape(sys.argv[1]) + "/s*t*.jsonl"))
if not sent: sys.exit("nothing was sent")
found = sum(1 for path in sent for word in own if re.search(r"(?<!\w)" + re.escape(word) + r"(?!\w)" if word[0].isalnum() else re.escape(word), open(path, errors="ignore").read(), re.I))
if found:
    print("something of this Mac's own went out")
    sys.exit(5)
