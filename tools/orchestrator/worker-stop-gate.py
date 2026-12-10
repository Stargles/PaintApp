#!/usr/bin/env python3
"""Stop hook: a PaintSoftware worker may not end its turn while its own background tasks run (owner, Dec 9:
"please fix these messages wasting your context" — each ended turn sends the orchestrator a note). It waits in the
foreground with worker-wait.sh and ends its turn only with a result, a red, or a merge-ready report.
Exempt: the orchestrator (its session id in /tmp/paintapp-orchestrator-session), other projects, and any session
while the iPad waits on the owner's Touch ID (/tmp/paintapp-touchid-told: a run may wait hours)."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import importlib.util
spec = importlib.util.spec_from_file_location("wt", os.path.join(os.path.dirname(os.path.abspath(__file__)), "worker-tasks.py"))
wt = importlib.util.module_from_spec(spec); spec.loader.exec_module(wt)

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
if "Kevin-P-PaintSoftware" not in data.get("transcript_path", ""):
    sys.exit(0)
try:
    orch = open("/tmp/paintapp-orchestrator-session").read().split()
except Exception:
    orch = []
if data.get("session_id") in orch or os.path.exists("/tmp/paintapp-touchid-told"):
    sys.exit(0)
_, found = wt.tasks()
# no age floor: a worker arms its wait a second before it stops (Dec 9, 04:06 slipped through)
if not found:
    sys.exit(0)
names = "; ".join(c[-70:] for _, _, c in found[:3])
print(json.dumps({"decision": "block", "reason":
    f"Your background task(s) are still running ({names}). Do not end your turn to wait: every ended turn sends the "
    "orchestrator a note (owner, Dec 9: 'please fix these messages wasting your context'). Wait in the foreground: "
    "run `/Users/juliapark/Desktop/Kevin.P/PaintSoftware/tools/orchestrator/worker-wait.sh` with timeout 600000 and repeat until a task ends with a "
    "result or a red; end your turn only to report a result, a red or merge-ready. If you must hand off, kill your own "
    "runs (recorded PIDs) first. (Only if you are the PaintSoftware orchestrator: append your session id "
    f"{data.get('session_id')} to /tmp/paintapp-orchestrator-session.)"}))
