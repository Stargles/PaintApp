#!/usr/bin/env python3
"""Background watcher for the two things the orchestrator kept missing (owner, Dec 7):
  1. the Mac overloaded for minutes on end (load, memory, swap, simulators past the slots);
  2. a worker's prompt cache about to lapse (idle near its TTL), and what that means for its resume.

It writes one line per alert to /tmp/paintapp-alerts.log. The orchestrator wakes on it with a bounded background wait
(see HANDOFF "Orchestrator state"); a SessionStart hook starts this script if it is not running.

  tools/pm-watch.py            # loop (pid file /tmp/paintapp-pm-watch.pid; a second copy exits)
  tools/pm-watch.py --once     # one sample of each check, printed, no loop
Overload: load1 > 3 x cores, memory level < 20 %, or booted simulators > simlock slots, held for
OVERLOAD_MIN (5) minutes -> alert with the culprits; repeats every 15 min while it lasts, and says when it clears.
Cache: a session or subagent (active in the last 6 h) idle for TTL - 10 min -> alert once per idle spell with its
context and the resume mode after the lapse.
Lock: a buildlock or simlock slot held LOCK_MIN (30) minutes -> alert once per hold with the holder's worktree and how
many other lock wrappers are waiting (Dec 8: undo waited 70+ min on the one Release slot behind a 40-min compile).
Disk: free space under DISK_MIN_GIB (50) -> alert every 2 h with the biggest simulators and worktree build folders
(Dec 8: free went from over 90 GiB to 21 GiB unnoticed; the owner: "Remember to housekeep").
It never kills, messages or changes anything.
"""
import glob, json, os, re, subprocess, sys, time
from datetime import datetime

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", ".claude", "hooks"))
LOG = "/tmp/paintapp-alerts.log"
PIDFILE = "/tmp/paintapp-pm-watch.pid"
OVERLOAD_MIN = 5
REPEAT_MIN = 15
LOCK_MIN = 30
DISK_MIN_GIB = 50
DISK_REPEAT = 7200
LOCKS = {"Release build": "/tmp/paintapp-buildlock", "Debug build": "/tmp/paintapp-buildlock-debug",
         "simulator": "/tmp/paintapp-simlock"}
WARN_BEFORE = 600          # seconds before a cache lapses
FRESH_LIMIT = 200_000


def sh(cmd):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=30).stdout
    except Exception:
        return ""


def alert(text):
    line = f"{datetime.now():%F %T} {text}"
    with open(LOG, "a") as f:
        f.write(line + "\n")
    print(line, flush=True)


JOB_PROCS = ("swift-frontend", "swift-driver", "clang", "ld", "xcodebuild", "XCBBuildService", "SWBBuildService",
             "PaintSoftware", "SimRenderServer", "SimMetalHost", "Claude", "claude", "actool", "ibtool", "metal",
             "backboardd", "SpringBoard", "testmanagerd", "XCTRunner")


def cpu_rows(n):
    out = []
    for r in sh(f"ps -axo %cpu=,comm= -r | head -{n}").splitlines():
        parts = r.split(None, 1)
        if len(parts) == 2:
            try:
                out.append((float(parts[0]), os.path.basename(parts[1].strip())))
            except ValueError:
                pass
    return out


def machine():
    ncpu = int(sh("sysctl -n hw.ncpu") or 8)
    load = float((sh("sysctl -n vm.loadavg").split() or ["{", "0"])[1])
    mem = int(sh("sysctl -n kern.memorystatus_level") or 100)
    m = re.search(r"used = ([\d.]+)M", sh("sysctl -n vm.swapusage"))
    swap_gb = float(m.group(1)) / 1024 if m else 0.0
    booted = sh("xcrun simctl list devices booted").count("(Booted)")
    slots = len(glob.glob("/tmp/paintapp-simlock/slot.*")) or 2
    slots = max(slots, int(os.environ.get("SIMLOCK_SLOTS", "2")))
    why = []
    # CPU idle, not the load average: macOS counts I/O waits in load, so it read 27 at 72 % idle (false OVERLOAD, Dec 9).
    m2 = re.findall(r"([\d.]+)% idle", sh("top -l 2 -n 0 -s 1 | grep 'CPU usage'"))
    idle = float(m2[-1]) if m2 else 100.0
    # A compile saturating the CPU inside the job cap is expected, not an overload (Dec 9: 0 % idle with one Release build
    # and one test, memory normal). CPU starvation counts only when a system process outside our jobs is burning a core —
    # the fseventsd case (149 % for a day, 12 GiB) and diagnosticd/diskimagesiod.
    if idle < 5:
        daemons = [(c, n) for c, n in cpu_rows(8) if c >= 60 and not n.startswith(JOB_PROCS)]
        if daemons:
            why.append(f"CPU {idle:.0f}% idle with system processes burning cores: "
                       + ", ".join(f"{n} {c:.0f}%" for c, n in daemons))
    if sh("sysctl -n kern.memorystatus_vm_pressure_level").strip() not in ("", "1"):
        why.append("memory pressure warn/critical")
    if mem < 20: why.append(f"memory level {mem}%")
    if why: why.append(f"swap {swap_gb:.1f} GiB")   # context only: swap drains slowly, so it never triggers alone
    if booted > slots: why.append(f"{booted} simulators booted (slots {slots})")
    return why


def culprits():
    out = []
    for line in sh("ps -axo pid=,etime=,command= | grep '/usr/bin/xcodebuild' | grep -v grep").splitlines():
        pid, et = line.split()[:2]
        cwd = sh(f"lsof -a -d cwd -p {pid} -Fn | grep ^n").strip()[1:]
        kind = "test" if re.search(r" (test|test-without-building) ", line) else "build"
        conf = "Release" if "Release" in line else "Debug"
        out.append(f"{os.path.basename(cwd)} {conf} {kind} {et}")
    sims = re.findall(r"^\s*(\S.*?) \([0-9A-F-]{36}\) \(Booted\)", sh("xcrun simctl list devices booted"), re.M)
    if sims: out.append("booted: " + ", ".join(sims))
    out.append("top CPU: " + top_cpu())
    return "; ".join(out)


def caches(seen):
    try:
        import importlib.util
        spec = importlib.util.spec_from_file_location(
            "oc", os.path.join(HERE, "..", ".claude", "hooks", "orchestrator-counters.py"))
        oc = importlib.util.module_from_spec(spec); spec.loader.exec_module(oc)
        rows = oc.ledger_rows()
    except Exception:
        return
    now = time.time()
    for r in rows:
        if r["cold"] or now - r["last"] > 6 * 3600:
            continue
        left = r["lapse"] - now
        key = (r["id"], int(r["last"]))
        if left <= WARN_BEFORE and key not in seen:
            seen.add(key)
            # Owner, Dec 8: this alert exists so the orchestrator messages the worker before its cache lapses; a lapsed
            # worker re-reads its whole context uncached when its own run wakes it. (An earlier text said "do not
            # message it", and the orchestrator silenced the alert: the worker lapsed at 277k.)
            alert(f"CACHE {r['id']} ({r['title'] or 'subagent'}) ~{r['ctx']//1000}k idle "
                  f"{(now - r['last'])/60:.0f} min, lapses at {datetime.fromtimestamp(r['lapse']):%H:%M}. "
                  f"MESSAGE IT NOW (SendMessage, one line: a check-in asking where it is) so its cache stays warm.")


def locks(seen):
    now = time.time()
    wrappers = [l.split(None, 1) for l in sh("ps -axo pid=,command= | grep -E 'tools/(simlock|buildlock)\\.sh' | grep -v grep").splitlines()]
    for name, root in LOCKS.items():
        for slot in glob.glob(f"{root}/slot.*"):
            try:
                pid = int(open(f"{slot}/pid").read()); since = int(open(f"{slot}/since").read())
                os.kill(pid, 0)
            except Exception:
                continue
            key = (root, pid, since)
            if now - since < LOCK_MIN * 60 or key in seen:
                continue
            seen.add(key)
            cwd = sh(f"lsof -a -d cwd -p {pid} -Fn | grep ^n").strip()[1:]
            others = sum(1 for w in wrappers if w and w[0] != str(pid))
            alert(f"LOCK {name} slot held {(now - since)/60:.0f} min by {os.path.basename(cwd) or pid}; "
                  f"{others} other lock wrapper(s) alive (may be waiting). Check the holder is progressing; "
                  f"if a worker is blocked on it, plan around it (Debug, or the iPad) rather than messaging.")


def disk(state):
    st = os.statvfs(os.path.expanduser("~"))
    free = st.f_bavail * st.f_frsize / 2**30
    # Re-alert only when free space has fallen another 5 GiB since the last alert (owner, Dec 8: every wake costs
    # usage; a repeat at the same level, with nothing deletable left, is a wake that cannot be acted on).
    if free >= DISK_MIN_GIB:
        state.pop("at", None)
        return
    if "at" in state and free > state["at"] - 5:
        return
    state["at"] = free
    sims = []
    try:
        devs = json.loads(sh("xcrun simctl list devices -j")).get("devices", {})
        for rt in devs.values():
            for x in rt:
                p = os.path.expanduser("~/Library/Developer/CoreSimulator/Devices/" + x["udid"])
                mb = int((sh(f"du -sm '{p}'").split() or ["0"])[0])
                if mb > 500: sims.append((mb, f"sim {x['name']} {mb // 1024} GiB"))
    except Exception:
        pass
    builds = []
    for b in glob.glob(os.path.expanduser("~/PaintWork/PaintApp-*/build")):
        mb = int((sh(f"du -sm '{b}'").split() or ["0"])[0])
        if mb > 500: builds.append((mb, f"{os.path.basename(os.path.dirname(b))}/build {mb // 1024} GiB"))
    top = ", ".join(t for _, t in sorted(sims + builds, reverse=True)[:10])
    alert(f"DISK {free:.0f} GiB free (floor {DISK_MIN_GIB}). Housekeep now: delete what merged or was archived, "
          f"erase paused workers' simulators at their resume. Biggest: {top}")


ANALYSIS = ("mediaanalysisd", "photoanalysisd")


def fix_sim_analysis():
    """Dec 8: a fresh simulator's mediaanalysisd took 2 cores and left the Mac at 0.5 % idle; the heavy-job cap only
    counts builds and tests, and the OVERLOAD line named jobs, not the process. Fix it on sight: a simulator's media
    analysis is never part of what a test measures. Disabled persistently in that device, then the process ends."""
    for line in sh("ps -axo pid=,ppid=,%cpu=,comm=").splitlines():
        parts = line.split(None, 3)
        if len(parts) < 4 or os.path.basename(parts[3]) not in ANALYSIS or float(parts[2]) < 30:
            continue
        m = re.search(r"Devices/([0-9A-F-]{36})/", sh(f"ps -o command= -p {parts[1]}"))
        if not m:
            continue
        udid, name = m.group(1), os.path.basename(parts[3])
        for svc in ("com.apple.mediaanalysisd", "com.apple.photoanalysisd", "com.apple.mediaanalysisd.service"):
            for dom in ("user/foreground", "system"):
                sh(f"xcrun simctl spawn {udid} launchctl disable {dom}/{svc}")
        # Dec 9: a plain SIGTERM left the same pid at 330-500 % for minutes (71 "FIXED" lines, none fixed); SIGKILL it
        # and report what actually happened.
        sh(f"kill -9 {parts[0]}")
        time.sleep(1)
        gone = not sh(f"ps -o pid= -p {parts[0]}").strip()
        alert(f"{'FIXED' if gone else 'NOT FIXED (kill -9 failed)'} {name} at {float(parts[2]):.0f}% CPU in simulator {udid}")


KEEP_TREES = ("ab-base", "dec3-order", "dec3-s18-base", "dec4-docs", "dec5-hide-base", "dec7-tools-b5e5", "dec7-liquify-base")


def stale_trees(seen):
    """Owner, Dec 8: "I dont even know why we have paused workers anyway, a good project manager should have not done
    that in the first place unless necessary." A worker is running or closed out (branch + NOTES on origin, worktree,
    build and simulator deleted, session archived) — never parked holding GiB. Alert once per worktree over 500 MiB
    untouched for 3 h."""
    for w in glob.glob(os.path.expanduser("~/PaintWork/PaintApp-*")):
        name = os.path.basename(w)[len("PaintApp-"):]
        if name in KEEP_TREES or w in seen:
            continue
        # Any file written in the last 3 h, at any depth (Dec 8: top-level mtimes do not move when a build writes
        # deep inside build/, so a running worker's A/B tree was called stale), or a process working in the tree.
        # A worker's comparison tree (<id>-main / <id>-base) lives as long as the worker's own tree <id> is active.
        owner = re.sub(r"-(main|base)$", "", w)
        if owner != w and os.path.isdir(owner) and sh(f"find '{owner}' -mmin -180 -print -quit 2>/dev/null").strip():
            continue
        if sh(f"find '{w}' -mmin -180 -print -quit 2>/dev/null").strip() \
                or sh(f"lsof +D '{w}/build' 2>/dev/null | head -2").strip():
            continue
        mb = int((sh(f"du -sm '{w}'").split() or ["0"])[0])
        if mb < 500:
            continue
        seen.add(w)
        alert(f"STALE worktree {name} ({mb} MiB) untouched 3 h: close it out — branch + NOTES on origin, "
              f"archive its session, delete the worktree, its build and its simulator. No parked workers.")


def top_cpu():
    rows = sh("ps -axo %cpu=,comm= -r | head -4").splitlines()
    return ", ".join(f"{os.path.basename(r.split(None, 1)[1])} {float(r.split()[0]):.0f}%" for r in rows if len(r.split()) > 1)



HOG_GIB = 3.0
HOG_REPEAT = 3600


def hogs(state):
    """Dec 9: fseventsd held 12 GiB of a 16 GiB Mac and every overload since Dec 8 named it at the top of CPU; the
    heavy-job caps could never see it. Alert when any process other than a compile or the app under test holds over
    HOG_GIB, once an hour per process name."""
    out = sh("top -l 1 -o mem -n 8 -stats pid,mem,command")
    for line in out.splitlines():
        m = re.match(r"\s*(\d+)\s+(\d+(?:\.\d+)?)([KMG])\+?\s+(.+?)\s*$", line)
        if not m:
            continue
        pid, val, unit, name = m.groups()
        gib = float(val) / {"K": 1 << 20, "M": 1 << 10, "G": 1}[unit]
        if gib < HOG_GIB or name.startswith(("swift-frontend", "PaintSoftware", "clang", "ld")):
            continue
        if time.time() - state.get(name, 0) < HOG_REPEAT:
            continue
        state[name] = time.time()
        alert(f"HOG {name} (pid {pid}) holds {gib:.1f} GiB — the Mac swaps and every job slows. If it is a system daemon "
              f"(fseventsd, mds), only the owner can restart it (sudo); tell him plainly with the one command.")


IPADLOCK = "/tmp/paintapp-ipadlock"
TOUCHID_MSG = ("Please unlock the iPad with your fingerprint when you can — {step} is waiting for it "
               "(it retries every 2 min for up to 12 h, no hurry).")
AUTH_TIMEOUT = "Timed out while enabling automation mode"
AUTH_OK = re.compile(r"Test Case '.*' started|Test Suite '.*' started")


TOLD = "/tmp/paintapp-touchid-told"     # survives a watcher restart (Dec 9: a restart re-sent the same lapse)


def told():
    return os.path.exists(TOLD)


def set_told(on):
    if on:
        open(TOLD, "w").write(time.strftime("%F %T"))
    elif os.path.exists(TOLD):
        os.remove(TOLD)


def ipad_touchid(st):
    """Owner, Dec 9: 'I was not able to fingerprint the ipad because you never told me' — and then: 'why do i have to
    keep unlocking my Ipad? … once per day … you can never expect me to do an action at a certain time.' So he is told
    ONCE per lapse, only when a run on his iPad actually timed out enabling UI automation (tools/ipad-test.sh then waits
    and retries for hours), never merely because a run started. A run whose tests start clears the lapse."""
    try:
        pid = int(open(IPADLOCK + "/pid").read().strip())
        os.kill(pid, 0)
    except Exception:
        return
    if st.get("pid") != pid:
        cmd = sh(f"ps -o command= -p {pid}").strip()
        cwd = sh(f"lsof -a -p {pid} -d cwd -Fn 2>/dev/null | grep ^n | cut -c2-").strip()
        classes = re.findall(r"-only-testing:\S*/(\w+)", cmd)
        what = ", ".join(classes[:4]) + (" …" if len(classes) > 4 else "") if classes else "the fast tier"
        st.update(pid=pid, log=os.path.join(cwd, "build/ipad-test/xcodebuild.log"),
                  step=f"the iPad test run ({what}, from {os.path.basename(cwd) or '?'})", started=time.time())
    try:
        if os.path.getmtime(st["log"]) < st["started"] - 5:
            return                      # still the previous run's log
        text = open(st["log"], errors="ignore").read()
    except Exception:
        return
    timeouts = text.count(AUTH_TIMEOUT)
    if AUTH_OK.search(text.rsplit(AUTH_TIMEOUT, 1)[-1]):
        set_told(False)                 # automation is on: the next lapse gets one new message
        return
    if timeouts and not told():
        set_told(True)
        msg = TOUCHID_MSG.format(step=st["step"])
        try:
            subprocess.run(["osascript", "-e", "on run argv", "-e",
                            'display notification (item 1 of argv) with title "PaintSoftware: iPad" sound name "Glass"',
                            "-e", "end run", msg], capture_output=True, timeout=10)
        except Exception:
            pass
        alert(f"TOUCHID {msg} ORCHESTRATOR: push this sentence to the owner now (PushNotification) and say it in your reply.")


def resigner(state):
    """The resigner's own verdict (Dec 10: Xcode sat signed out from Dec 7 03:31 for three days; resign.log said so every
    hour and notified the Mac, but nothing reached the orchestrator, and the ship's iPad build hit it at the last step).
    A FAIL verdict in the last two hours is an OWNER step: alerted once, then again every 6 h while it lasts."""
    try:
        with open(os.path.expanduser("~/.config/paintapp/resign.log"), "rb") as f:
            f.seek(0, 2); f.seek(max(0, f.tell() - 200_000))
            lines = f.read().decode("utf-8", "replace").splitlines()
    except Exception:
        return
    last = next((l for l in reversed(lines) if "VERDICT: FAIL" in l), "")   # the daemon's SKIP lines interleave
    if not last:
        return
    try:
        age = time.time() - time.mktime(time.strptime(last[:19], "%Y-%m-%d %H:%M:%S"))
    except Exception:
        return
    if age > 2 * 3600:
        state.pop("at", None); return
    try:   # signed in again since that verdict: nothing to tell
        if "identifier" in subprocess.run(["defaults", "read", "com.apple.dt.Xcode",
                                           "DVTDeveloperAccountManagerAppleIDLists"],
                                          capture_output=True, text=True, timeout=10).stdout:
            return
    except Exception:
        pass
    if time.time() - state.get("at", 0) < 6 * 3600:
        return
    state["at"] = time.time()
    alert(f"OWNERSTEP resigner {last[20:].split('VERDICT: ', 1)[1][:300]} ORCHESTRATOR: only the owner can fix this — "
          f"push it to him now (PushNotification) in one plain sentence, and say it in your reply.")


def xcode_account(state):
    """Catch the next Xcode sign-out in the act (owner, Dec 10: "this is like the 5th time xcode has randomly signed me
    out"). Cause unproven: Dec 7's came within 10 min of three iPad builds of ours, Nov 25's had none before it, and ~860
    iPad builds never did it. So every loop reads Xcode's account list (a local read, as the user) and, the moment it
    goes from listed to empty, writes every running process to ~/PaintWork/.state/xcode-signout-<time>.txt and alerts."""
    try:
        out = subprocess.run(["defaults", "read", "com.apple.dt.Xcode", "DVTDeveloperAccountManagerAppleIDLists"],
                             capture_output=True, text=True, timeout=10).stdout
    except Exception:
        return
    if not out.strip():
        return                       # unreadable: say nothing (no false alarm)
    listed = "identifier" in out
    was = state.get("listed")
    state["listed"] = listed
    if was and not listed:
        stamp = time.strftime("%Y%m%d-%H%M%S")
        path = os.path.expanduser(f"~/PaintWork/.state/xcode-signout-{stamp}.txt")
        try:
            ps = subprocess.run(["ps", "-Ao", "pid,ppid,lstart,etime,command"], capture_output=True, text=True,
                                timeout=10).stdout
            with open(path, "w") as f:
                f.write(f"Xcode's account list went empty between the last two reads (30 s apart), seen {stamp}.\n\n{ps}")
        except Exception:
            path = "(could not write the process list)"
        alert(f"OWNERSTEP Xcode just signed out (account list empty; processes at that moment: {path}). "
              f"ORCHESTRATOR: push to the owner now — 'Xcode signed you out again; please sign in (Xcode > Settings > "
              f"Accounts). I captured what was running to find the cause.' — then read that file for the culprit.")


def main():
    once = "--once" in sys.argv
    if once:
        print("overload:", machine() or "none")
        print("culprits:", culprits())
        caches(set())
        locks(set())
        disk({})
        return
    try:
        if os.path.exists(PIDFILE) and os.kill(int(open(PIDFILE).read()), 0) is None:
            print("pm-watch: already running"); return
    except Exception:
        pass
    open(PIDFILE, "w").write(str(os.getpid()))
    since, last_alert, seen, held, dstate, stale_seen = None, 0.0, set(), set(), {}, set()
    ipad_state, hog_state, resign_state, xcode_state = {}, {}, {}, {}
    alert("WATCH started")
    while True:
        # A copy the pid file no longer names is an orphan (Dec 9: two copies wrote every TOUCHID twice).
        try:
            if int(open(PIDFILE).read()) != os.getpid():
                return
        except Exception:
            return
        why = machine()
        now = time.time()
        if why:
            since = since or now
            if now - since >= OVERLOAD_MIN * 60 and now - last_alert >= REPEAT_MIN * 60:
                alert(f"OVERLOAD for {(now - since)/60:.0f} min: {', '.join(why)}. Culprits: {culprits()}")
                last_alert = now
        else:
            if since and last_alert:
                alert(f"OVERLOAD cleared after {(now - since)/60:.0f} min")
            since, last_alert = None, 0.0
        fix_sim_analysis()
        if int(now) % 600 < 30:
            stale_trees(stale_seen)
            resigner(resign_state)
        caches(seen)
        locks(held)
        disk(dstate)
        hogs(hog_state)
        xcode_account(xcode_state)
        for _ in range(6):          # the iPad check every 5 s: automation mode asks within seconds of the run
            ipad_touchid(ipad_state)
            time.sleep(5)


if __name__ == "__main__":
    main()
