#!/usr/bin/env python3
"""Stop hook for the orchestrator: never ask the owner to hand over his files, scenes or steps because a recording
could not rebuild what he did. Owner, Dec 9 ~7:40 pm: "That is a failure of the recorder. I have said this many times
before that the recorder failing to accurately recreate what I did is a recorder failure, not a problem on my end."
(I had asked him to AirDrop two projects because the recording held no stroke geometry.) The answer is always a
recorder fix (CLAUDE.md: "Never ask the owner what a recording should have said — extend what it records").

Scans everything the orchestrator said to him since his last message: reply text plus the strings in wrap_up /
AskUserQuestion / PushNotification inputs."""
import json, re, sys

ASK = re.compile(
    r"(air ?drop|send (me|over|us)|share|export|upload|copy)\b[^.?!\n]{0,60}\b(projects?|files?|scenes?|packages?|"
    r"drawings?|recordings?|documents?)\b"
    r"|steps to reproduce|what (exactly )?did you (draw|do)|re-?record|record (it|that|this) again",
    re.I)
TOOLS = ("mcp__ccd_turn__wrap_up", "AskUserQuestion", "PushNotification")


def strings(x):
    if isinstance(x, str):
        yield x
    elif isinstance(x, dict):
        for v in x.values():
            yield from strings(v)
    elif isinstance(x, list):
        for v in x:
            yield from strings(v)


try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
try:
    orch = open("/tmp/paintapp-orchestrator-session").read().split()
except Exception:
    orch = []
if d.get("session_id") not in orch or d.get("stop_hook_active"):
    sys.exit(0)
said = []
try:
    for line in open(d.get("transcript_path", "")):
        try:
            e = json.loads(line)
        except Exception:
            continue
        c = e.get("message", {}).get("content", [])
        if e.get("type") == "user" and (isinstance(c, str) or any(
                isinstance(x, dict) and x.get("type") == "text" for x in c)):
            said = []                       # his own message: start over
        elif e.get("type") == "assistant" and isinstance(c, list):
            for x in c:
                if not isinstance(x, dict):
                    continue
                if x.get("type") == "text":
                    said.append(x.get("text", ""))
                elif x.get("type") == "tool_use" and x.get("name") in TOOLS:
                    said.extend(strings(x.get("input", {})))
except Exception:
    sys.exit(0)
hit = next((m.group(0) for s in said for m in [ASK.search(s)] if m), None)
if hit:
    print(json.dumps({"decision": "block", "reason":
        f"You asked the owner for his files/steps ('{hit}'). A recording that cannot rebuild what he did is a RECORDER "
        "failure (owner, Dec 9: 'the recorder failing to accurately recreate what I did is a recorder failure, not a "
        "problem on my end'). Withdraw the ask; have a worker extend the recorder (and work from stand-ins meanwhile)."}))
