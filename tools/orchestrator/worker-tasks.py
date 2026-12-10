#!/usr/bin/env python3
"""The background shells (run_in_background Bash tasks) of the Claude Code session that runs this script.
Shared by worker-wait.sh and worker-stop-gate.py. Prints `pid<TAB>etime_s<TAB>command-tail` per task.
Owner, Dec 9: "please fix these messages wasting your context" — a worker that ends its turn to wait sends the
orchestrator a note every time; so a worker waits in the foreground instead and ends its turn only with a result."""
import os, subprocess, sys

def rows():
    out = subprocess.run(["ps", "-Ao", "pid=,ppid=,etime=,command="], capture_output=True, text=True).stdout
    procs = {}
    for line in out.splitlines():
        parts = line.split(None, 3)
        if len(parts) == 4:
            procs[int(parts[0])] = (int(parts[1]), parts[2], parts[3])
    return procs

def secs(et):
    d, _, t = et.rpartition("-")
    p = [int(x) for x in t.split(":")]
    while len(p) < 3:
        p.insert(0, 0)
    return int(d or 0) * 86400 + p[0] * 3600 + p[1] * 60 + p[2]

def tasks(exclude=()):
    procs = rows()
    pid, chain = os.getpid(), set()
    while pid in procs and "claude.app/Contents/MacOS/claude" not in procs[pid][2]:
        chain.add(pid)
        pid = procs[pid][0]
    if pid not in procs:
        return None, []
    claude = pid
    found = []
    for p, (pp, et, cmd) in procs.items():
        if pp == claude and p not in chain and p not in exclude and "shell-snapshots/snapshot-" in cmd:
            body = cmd.split("eval ", 1)[-1] if "eval " in cmd else cmd
            body = body.split(" < /dev/null && pwd -P", 1)[0]
            found.append((p, secs(et), body[-160:].replace("\n", " ")))
    return claude, found

if __name__ == "__main__":
    ex = {int(x) for x in sys.argv[1:]}
    claude, found = tasks(ex)
    for p, s, c in found:
        print(f"{p}\t{s}\t{c}")
