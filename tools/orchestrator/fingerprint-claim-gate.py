#!/usr/bin/env python3
"""Stop hook for the orchestrator: never ask the owner for his fingerprint unless pm-watch has an open Touch ID lapse
(/tmp/paintapp-touchid-told). Owner, Dec 9 ~3:25 pm: "the ipad is running already, not sure why you told me to
fingerprint it" — I had relayed a worker's claim without checking. The lapse file is the only evidence."""
import json, os, re, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
try:
    orch = open("/tmp/paintapp-orchestrator-session").read().split()
except Exception:
    orch = []
if d.get("session_id") not in orch or d.get("stop_hook_active") or os.path.exists("/tmp/paintapp-touchid-told"):
    sys.exit(0)
last = ""
try:
    for line in open(d.get("transcript_path", "")):
        try:
            e = json.loads(line)
        except Exception:
            continue
        if e.get("type") == "assistant":
            c = e.get("message", {}).get("content", [])
            t = "".join(x.get("text", "") for x in c if isinstance(x, dict) and x.get("type") == "text")
            if t:
                last = t
except Exception:
    sys.exit(0)
if re.search(r"(fingerprint|touch ?id|unlock the ipad)", last, re.I) and re.search(r"(please|waiting for your|needs your|when you can)", last, re.I):
    print(json.dumps({"decision": "block", "reason":
        "Your reply asks the owner for his fingerprint, but pm-watch has no open Touch ID lapse (/tmp/paintapp-touchid-told is "
        "absent). Only a TOUCHID alert justifies asking (owner, Dec 9: 'the ipad is running already, not sure why you told me "
        "to fingerprint it'). Never relay a worker's claim. Correct the reply."}))
