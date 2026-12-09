#!/usr/bin/env python3
"""Hard counters for the orchestrator's repeated mistakes (owner, Dec 7: "Every time you make a mistake, you must
build a hard counter for it").

One script, four hooks and two commands. Every hook fails open: anything it can't read is allowed.

Hooks (registered in ~/.claude/settings.json; they load at the next session start, never mid-session):
  PostToolUse mcp__ccd_session_mgmt__get_usage  -> log the 5-hour reading and inject the burn projection.
  PreToolUse  Agent|mcp__ccd_session__start_session
                                               -> refuse a start without a reading in the last 15 min, or while the
                                                  projection at the window's end is over 95 %.
  PreToolUse  SendMessage|mcp__ccd_session_mgmt__send_message
                                               -> refuse waking a cold session/subagent over 200k (fresh worker);
                                               -> refuse machine housekeeping by message (simulators, locks, swap:
                                                  fix it with a tool); refuse a pause/stop message until it carries
                                                  "[cache: ...]" (the target's context and when its cache lapses).
  PreToolUse  Bash (background)              -> refuse a sleep that outlasts the orchestrator's 1-hour cache.
  PreToolUse  AskUserQuestion                  -> refuse asking the owner for a fingerprint/passcode; asking
                                                  him to unlock is fine, blocking on it is not.
Commands:
  orchestrator-counters.py usage <percent> <resetsAt ISO>   log a reading by hand and print the projection
  orchestrator-counters.py ledger                           every session/subagent: context, cache lapse, resume mode
"""
import glob, json, os, re, subprocess, sys, time
from datetime import datetime, timezone

PM_ASK = re.compile(r"\b(purge|delete|erase|clean ?up|housekeep|disk|cache|simulator|archive|merge|rebase|branch|worker|"
                    r"session|lock|hook|worktree|deriveddata|build folder|restart|retry|rerun|re-run)", re.I)
LOG = os.path.expanduser("~/.config/paintapp/usage-log.tsv")
TARGET = 95.0                 # pace-to-95 ruling (until Wed Dec 9); afterwards the plain rule is 100
FRESH_LIMIT = 200_000         # over this and cold: a fresh worker from branch + NOTES, never a resume
PROJ = os.path.expanduser("~/.claude/projects/-Users-juliapark-Desktop-Kevin-P-PaintSoftware")
APP = os.path.expanduser("~/Library/Application Support/Claude/claude-code-sessions")


def deny(reason):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
          "permissionDecision": "deny", "permissionDecisionReason": reason}}))
    sys.exit(0)


def context(text):
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": text}}))


# ---------- usage ----------
WEEKLY = os.path.expanduser("~/.config/paintapp/weekly.txt")
ORCH_CONTEXT_MAX = 200_000
WEEKLY_PER_WINDOW = 12.0   # % of the weekly limit one full 5-h window cost (MEASURED Dec 8: 0->51 % = 62->68 % weekly)


def weekly_allowed():
    """The 5-h-window burn (%/h) that spends the weekly limit exactly at its reset (owner, Dec 8), or None."""
    try:
        t, wk, allowed = open(WEEKLY).read().split("\t")[:3]
        return float(allowed) if time.time() - float(t) < 3600 else None
    except Exception:
        return None


def readings():
    out = []
    try:
        for line in open(LOG):
            t, pct, reset = line.split("\t")[:3]
            out.append((float(t), float(pct), norm(reset)))
    except Exception:
        pass
    return out


def norm(reset):
    return reset.strip()[:16]          # to the minute: the same window reports resetsAt with varying milliseconds


def log_reading(pct, reset):
    reset = norm(reset)
    if os.environ.get("COUNTERS_DRYRUN"):
        return   # pipe-tests set this so a synthetic reading never lands in the live log (Dec 8: two did)
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    # Usage never falls within one window. Dec 8: a hand-run `usage 44` replayed an old figure after a 49 % reading and
    # skewed the projection; a lower reading for the same reset is stale, so it is refused.
    same = [p for (_, p, r) in readings() if r == reset]
    if same and pct < max(same):
        print(f"orchestrator-counters: refused stale reading {pct}% (already {max(same)}% this window); take a fresh "
              "get_usage instead of replaying a number", file=sys.stderr)
        return
    with open(LOG, "a") as f:
        f.write(f"{time.time():.0f}\t{pct}\t{reset}\n")


def projection():
    """(text, projected_pct or None, age_s of the last reading)"""
    r = readings()
    if not r:
        return "no usage reading logged", None, 1e9
    t1, p1, reset = r[-1]
    age = time.time() - t1
    try:
        reset_t = datetime.fromisoformat(reset + ":00+00:00").timestamp()
    except Exception:
        return f"{p1:.0f}% (reset time unreadable)", None, age
    left_h = max(0.0, (reset_t - time.time()) / 3600)
    # slope over the readings in this window from >= 10 min back (a cold start bursts)
    same = [x for x in r if x[2] == reset and x[1] <= p1]
    base = next((x for x in reversed(same) if t1 - x[0] >= 600), None)   # the latest reading >= 10 min old: the current rate
    if base is None:
        return (f"{p1:.0f}% used, {left_h*60:.0f} min to reset; burn unknown (need a reading >= 10 min older "
                f"in this window). Budget to {TARGET:.0f}%: {(TARGET-p1)/max(left_h,1e-6):.1f}%/h"), None, age
    burn = (p1 - base[1]) / max((t1 - base[0]) / 3600, 1e-6)
    proj = p1 + burn * left_h
    allowed = (TARGET - p1) / max(left_h, 1e-6)
    verdict = "OK" if proj <= TARGET else ("OVER — start nothing, resume nothing; stay quiet" if proj < 100
                                           else "WILL HIT THE LIMIT — start nothing; if it lands mid-task, "
                                                "the cheapest cut is a worker whose output is void anyway")
    hit = ""
    if burn > 0 and p1 + burn * left_h > 100:
        hit = f", hits 100% in ~{(100-p1)/burn*60:.0f} min"
    return (f"{p1:.0f}% used, {left_h*60:.0f} min to reset; burn {burn:.1f}%/h over the last "
            f"{(t1-base[0])/60:.0f} min -> {proj:.0f}% at reset{hit}. Allowed burn to {TARGET:.0f}%: "
            f"{allowed:.1f}%/h. {verdict}"), proj, age


# ---------- sessions ----------
def transcript_ctx(path):
    last, ttl = None, 300
    try:
        with open(path) as f:
            for line in f:
                if '"usage"' not in line:
                    continue
                try:
                    m = json.loads(line).get("message")
                except Exception:
                    continue
                if isinstance(m, dict) and isinstance(m.get("usage"), dict):
                    last = m["usage"]
                    cc = last.get("cache_creation") or {}
                    if cc.get("ephemeral_1h_input_tokens"):
                        ttl = 3600
    except Exception:
        return None, None
    if not last:
        return None, None
    ctx = sum(int(last.get(k) or 0) for k in ("input_tokens", "cache_read_input_tokens",
                                                "cache_creation_input_tokens"))
    return ctx, ttl


def ledger_rows():
    rows = []
    for rec in glob.glob(os.path.join(APP, "*", "*", "local_*.json")):
        try:
            d = json.load(open(rec))
        except Exception:
            continue
        if d.get("isArchived"):
            continue
        cli = d.get("cliSessionId")
        path = os.path.join(PROJ, f"{cli}.jsonl")
        if not cli or not os.path.exists(path):
            continue
        rows.append((d.get("sessionId"), d.get("title") or "", path))
    for path in glob.glob(os.path.join(PROJ, "*", "subagents", "agent-*.jsonl")):
        if time.time() - os.path.getmtime(path) < 86400:
            rows.append((os.path.basename(path)[6:-6], "subagent", path))
    out = []
    for sid, title, path in rows:
        ctx, ttl = transcript_ctx(path)
        if ctx is None:
            continue
        mtime = os.path.getmtime(path)
        lapse = mtime + ttl
        cold = time.time() > lapse
        mode = "message" if (not cold or ctx <= FRESH_LIMIT) else "FRESH worker (cold, over 200k)"
        out.append(dict(id=sid, title=title[:40], ctx=ctx, last=mtime, lapse=lapse, cold=cold, mode=mode))
    out.sort(key=lambda r: -r["last"])
    return out


def fmt_row(r):
    hm = lambda t: datetime.fromtimestamp(t).strftime("%H:%M")
    state = f"cold since {hm(r['lapse'])}" if r["cold"] else f"warm until {hm(r['lapse'])}"
    return (f"{r['id']} | {r['title']} | ~{r['ctx']//1000}k | last {hm(r['last'])} | {state} | "
            f"if resumed after a lapse: {'message' if r['ctx'] <= FRESH_LIMIT else 'FRESH worker'}")


# ---------- hooks ----------
MACHINE = re.compile(r"simctl|simulators? (are|is)? ?booted|shut (it|them|your simulator) down|simlock|buildlock|"
                     r"\bswap\b|load average|\bbooted\b", re.I)
PAUSE = re.compile(r"\b(pause|paused|stop (now|here|your)|end your turn)\b", re.I)
IPAD_ASK = re.compile(r"(fingerprint|touch ?id|passcode|face ?id|authenticat)", re.I)


APP_SESSIONS = os.path.expanduser("~/Library/Application Support/Claude/claude-code-sessions")


def is_worker(d):
    """The gates are for the orchestrator. Dec 8: registered globally, they refused the undo worker's report to the
    orchestrator. A worker is a subagent (agent_id in the payload) or an app session spawned by another
    (`spawnedFrom` in its app record)."""
    if d.get("agent_id"):
        return True
    sid = d.get("session_id") or ""
    for f in glob.glob(f"{APP_SESSIONS}/*/*/local_*.json"):
        try:
            rec = json.load(open(f))
        except Exception:
            continue
        if rec.get("cliSessionId") == sid:
            return bool(rec.get("spawnedFrom"))
    return False


MAIN_CHECKOUT = "/Users/juliapark/Desktop/Kevin.P/PaintSoftware"
ALERT_WAIT_PID = "/tmp/paintapp-alert-wait.pid"


def alert_wait_alive():
    try:
        os.kill(int(open(ALERT_WAIT_PID).read().strip()), 0)
        return True
    except Exception:
        return False


def stop_gate(d):
    """Dec 8 (owner): pm-watch logged OVERLOAD but nothing woke the orchestrator — the alert wait had not been re-armed
    after a compaction. The orchestrator may not end a turn while builds or tests run and tools/alert-wait.sh is not
    waiting."""
    if d.get("stop_hook_active") or is_worker(d) or not (d.get("cwd") or "").startswith(MAIN_CHECKOUT):
        return
    if alert_wait_alive():
        return
    if not subprocess.run(["pgrep", "-x", "xcodebuild"], capture_output=True).stdout.strip():
        return
    print(json.dumps({"decision": "block", "reason":
        "Builds or tests are running and no alert wait is armed, so an OVERLOAD/LOCK/DISK alert would not wake you. "
        "Run tools/alert-wait.sh as a background Bash command (run_in_background), then end the turn."}))
    sys.exit(0)


def hook(d):
    tool = d.get("tool_name", "")
    ti = d.get("tool_input") or {}
    event = d.get("hook_event_name", "")
    if event == "Stop":
        return stop_gate(d)
    if tool.endswith("archive_session") and is_worker(d):
        # Dec 8 (owner): every worker spent an extra turn trying to archive itself, being refused by auto mode, and
        # reporting it. The orchestrator archives workers after reading their report.
        deny("Workers never archive sessions: the orchestrator archives you after reading your report. Do not retry "
             "and do not mention this in your report; just end your turn.")
    if tool != "AskUserQuestion" and not (event == "PostToolUse" and tool.endswith("get_usage")) and is_worker(d):
        return
    if event == "PostToolUse" and tool.endswith("get_usage"):
        resp = d.get("tool_response")
        text = resp if isinstance(resp, str) else json.dumps(resp, ensure_ascii=False)
        m = re.search(r'5-hour limit[^}]*?"percentUsed"\s*:\s*([\d.]+)[^}]*?"resetsAt"\s*:\s*"([^"]+)"',
                      text.replace('\\"', '"'))
        if m:
            log_reading(float(m.group(1)), m.group(2))
            msg = "usage pace: " + projection()[0]
            w = re.search(r'Weekly .{1,8}?all models[^}]*?"percentUsed"\s*:\s*([\d.]+)[^}]*?"resetsAt"\s*:\s*"([^"]+)"',
                          text.replace('\\"', '"'))
            if w:
                # Owner, Dec 8: use the weekly limit up before it resets, else tokens are wasted. A full 5-h window
                # cost ~12 % weekly (measured Dec 8), so the most the remaining windows can spend is ~12 % each.
                from datetime import datetime as _dt
                left_h = (_dt.fromisoformat(w.group(2).replace("Z", "+00:00")).timestamp() - time.time()) / 3600
                wk = float(w.group(1))
                allowed5h = (100.0 - wk) / max(left_h, 1e-6) * (100.0 / WEEKLY_PER_WINDOW)
                with open(os.devnull if os.environ.get("COUNTERS_DRYRUN") else WEEKLY, "w") as f:
                    f.write(f"{time.time():.0f}\t{wk}\t{allowed5h:.2f}\n")
                msg += (f" | weekly {wk:.0f}%, {left_h:.0f} h to reset: using it up exactly then allows "
                        f"~{allowed5h:.1f}%/h of the 5-h window (a full window ~{WEEKLY_PER_WINDOW:.0f}% weekly)")
            c = re.search(r'"session"\s*:\s*"self"[^}]*?"tokensUsed"\s*:\s*(\d+)', text.replace('\\"', '"'))
            if c and int(c.group(1)) > ORCH_CONTEXT_MAX and not is_worker(d):
                # Owner, Dec 8: at 424k every orchestrator call processed the whole context; with dozens of calls an
                # hour that cost most of a 5-h window. Above this, the first act is asking the owner to /compact.
                msg += (f" | YOUR CONTEXT IS {int(c.group(1))//1000}k (> {ORCH_CONTEXT_MAX//1000}k): every call costs "
                        "that much. Make sure HANDOFF is current, then ask the owner to /compact now, before any other work.")
            context(msg)
        return
    if tool in ("Agent", "mcp__ccd_session__start_session"):
        if tool == "Agent" and ti.get("subagent_type") in ("Explore", "web-fetch", "Plan", "claude-code-guide",
                                                           "statusline-setup"):
            return
        brief = (ti.get("prompt") or "") + " " + (ti.get("background") or "")
        low = [int(n) for n in re.findall(r"(\d{3})\s*k\b[^.\n]{0,40}context|context[^.\n]{0,40}?(\d{3})\s*k\b", brief)
               for n in (n if isinstance(n, tuple) else (n,)) if n and int(n) < 350]
        if low:
            # Owner, Dec 4 (global CLAUDE.md): hand off past ~350k, up to 400k. Dec 8: a brief said ~300k.
            deny(f"orchestrator-counters: the brief sets a context hand-off at {low[0]}k; the owner's rule is ~350-400k "
                 "(global CLAUDE.md). Fix the number and resend.")
        text, proj, age = projection()
        if age > 900:
            deny(f"orchestrator-counters: no get_usage reading in the last 15 min ({text}). Take one first.")
        if proj is not None and proj > TARGET:
            deny(f"orchestrator-counters: usage pace says no new worker: {text}")
        wa = weekly_allowed()
        b = re.search(r"burn ([\d.]+)%/h", text)
        if wa is not None and b and float(b.group(1)) > wa:
            deny(f"orchestrator-counters: the weekly limit (owner, Dec 8: use it up exactly by its reset) allows "
                 f"~{wa:.1f}%/h of the 5-h window; burning {b.group(1)}%/h. Start nothing until the burn drops.")
        return
    if tool in ("SendMessage", "mcp__ccd_session_mgmt__send_message"):
        msg = ti.get("message") or ""
        to = (ti.get("to") or ti.get("session_id") or "").split(" [")[0]
        if to == "main":
            return
        row = next((r for r in ledger_rows() if r["id"] == to or (to and to in r["id"])), None)
        if row and row["cold"] and row["ctx"] > FRESH_LIMIT:
            deny(f"orchestrator-counters: {fmt_row(row)}. Its cache is cold and it holds over 200k: a message re-reads all "
                 "of it uncached. Start a fresh worker from its branch + NOTES.md instead.")
        if MACHINE.search(msg):
            deny("orchestrator-counters: machine housekeeping (simulators, locks, swap, load) is never a message to a "
                 "worker: it breaks their focus and pollutes their context (owner, Dec 7). Fix it with a tool "
                 "(tools/sim-reaper.sh, the capacity guard, a lock) or by hand on recorded PIDs.")
        if PAUSE.search(msg) and "[cache:" not in msg:
            row = next((r for r in ledger_rows() if r["id"] == to or to in r["id"]), None)
            info = fmt_row(row) if row else "target not found in the ledger"
            deny("orchestrator-counters: a pause lets the target's cache lapse after its TTL (sessions 1 h). "
                 f"Account for it first: {info}. Record the resume mode in HANDOFF, then resend with "
                 "'[cache: <ctx>k, lapses <time>, resume by message|fresh]' in the message.")
        return
    if tool == "Bash" and ti.get("run_in_background"):
        # The orchestrator's own 1-hour cache (global CLAUDE.md: waits stay under an hour). Dec 7: a wake set 1 h 40 m
        # out would have re-read ~230k uncached.
        cmd = ti.get("command") or ""
        if re.search(r"\bsleep\s+\$", cmd):
            deny("orchestrator-counters: a computed background sleep can outlast your 1-hour prompt cache. Pass a "
                 "literal of at most 3300 s; for a later time, chain wakes under 55 min each.")
        long = [int(n) for n in re.findall(r"\bsleep\s+(\d+)", cmd) if int(n) > 3300]
        if long:
            deny(f"orchestrator-counters: background sleep {long[0]} s outlasts your 1-hour prompt cache; the next "
                 "turn would re-read your whole context uncached. Wake at most 3300 s out and chain.")
        return
    if tool == "AskUserQuestion" or tool.endswith("wrap_up"):
        # Owner, Dec 8: "This is your decision to make, not mine. I put you in charge of project management and I will
        # not babysit you" — after I asked him whether to purge simulator caches. His calls are product, his own
        # iPad/data and physical actions; housekeeping, merges, workers, locks and tooling are mine.
        q = json.dumps(ti.get("ask", "") if tool.endswith("wrap_up") else ti, ensure_ascii=False).lower()
        if PM_ASK.search(q):
            deny("orchestrator-counters: that question is project management — yours to decide, not the owner's "
                 "(owner, Dec 8: 'I will not babysit you'). Decide, act, and report what you did.")
    if tool == "AskUserQuestion":
        blob = json.dumps(ti)
        if "ipad" in blob.lower() and IPAD_ASK.search(blob):
            deny("orchestrator-counters: never ask the owner for a fingerprint or passcode (owner, Dec 7). Asking him "
                 "to unlock the iPad is fine, but never block on it: carry on with the simulator meanwhile.")


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "usage":
        log_reading(float(sys.argv[2]), sys.argv[3])
        print(projection()[0])
        return
    if len(sys.argv) > 1 and sys.argv[1] == "ledger":
        for r in ledger_rows():
            print(fmt_row(r))
        return
    try:
        d = json.load(sys.stdin)
    except Exception:
        return
    try:
        hook(d)
    except SystemExit:
        raise
    except Exception:
        return


if __name__ == "__main__":
    main()
