#!/bin/bash
# **Every copy runs main's rules** (Dec 8: a lock fix merged to main never reached workers branched before it — each runs
# tools/simlock.sh from its own worktree — and two of them ran a timed playcheck beside a Release build at load 145).
# A worktree's copy hands over to the main checkout's copy, so a lock rule takes effect machine-wide the moment it merges.
SIMLOCK_MAIN=/Users/juliapark/Desktop/Kevin.P/PaintSoftware/tools/simlock.sh
if [ -z "${SIMLOCK_DELEGATED:-}" ] && [ -x "$SIMLOCK_MAIN" ] && [ "$(cd "$(dirname "$0")" && pwd)/$(basename "$0")" != "$SIMLOCK_MAIN" ]; then
    exec env SIMLOCK_DELEGATED=1 "$SIMLOCK_MAIN" "$@"
fi
# Run a command while holding one of N test slots, so concurrent sessions queue instead of
# saturating the machine.
#
# **Why this exists.** CLAUDE.md tells each session to take a simulator of its own, which prevents
# sessions from erasing each other's device — but it says nothing about how many may run at once,
# and `pgrep -fl xcodebuild` as a check fails exactly when it matters: six agents each look, each
# see an idle machine, and all six start. Measured 2026-08-16 with that guidance in force and every
# session obeying it: 8 cores, 5 booted simulators, 5 concurrent `xcodebuild` runs, 1-3% idle. Under
# that load an XCUITest suite does not merely run slowly, it produces *wrong answers* — a shape-hold
# test failed and passed on the same binary depending on contention, and an agent spent a cycle
# diagnosing a threshold constant against what was really CPU starvation.
#
# The device name `eraser-mutex-test` has implied a mutex since long before one existed. This is it.
#
# **Why slots rather than one exclusive lock.** The fast logic tier is ~250 s of work and the full
# UI suite is ~19 min (CLAUDE.md's cost model). Serialising everything would make three agents' logic
# runs take 12 minutes of wall clock for 4 minutes of work. Two slots keeps both cores-per-run and
# throughput reasonable on an 8-core machine; raise SIMLOCK_SLOTS on a bigger one.
#
# **Why mkdir and not flock.** macOS ships no flock(1). `mkdir` is atomic on every filesystem this
# repo will see, which is the whole requirement.
#
# Usage:
#   tools/simlock.sh xcodebuild test -project ... -destination ...
#   SIMLOCK_SLOTS=3 tools/simlock.sh ./some-long-run.sh
#
# Waits indefinitely by default; set SIMLOCK_TIMEOUT to bound it (exit 75 on timeout, the
# conventional EX_TEMPFAIL, so a caller can tell "never ran" from "ran and failed").

set -uo pipefail

SLOTS="${SIMLOCK_SLOTS:-2}"
TIMEOUT="${SIMLOCK_TIMEOUT:-0}"
LOCK_ROOT="${SIMLOCK_ROOT:-/tmp/paintapp-simlock}"

[ $# -gt 0 ] || { echo "simlock: no command given" >&2; exit 64; }

mkdir -p "$LOCK_ROOT"
held=""

release() {
    [ -n "$held" ] && rm -rf "$held"
    held=""
}
trap 'release' EXIT
# INT/TERM must also end the script: a trap that only releases leaves a queued waiter polling for a slot after `kill`
# (Dec 7: a TERM'd waiter kept running and had to be SIGKILLed).
trap 'release; exit 143' INT TERM

# A slot whose owning process is gone is debris from a run that was killed rather than finishing.
# Reclaim it: the alternative is that one ^C wedges the machine for every later session.
reap_stale() {
    for dir in "$LOCK_ROOT"/slot.*; do
        [ -d "$dir" ] || continue
        pid=$(cat "$dir/pid" 2>/dev/null) || continue
        [ -n "$pid" ] || continue
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "simlock: reclaiming slot from dead pid $pid" >&2
            rm -rf "$dir"
        fi
    done
}

# Heavy-job cap (Dec 8). The slots alone allow a Release build, a Debug build and two simulator tests at once; on this
# 8-core, 16 GiB Mac that swapped (6-7 GiB) and drove load to 120-320, every timing void and UI tests crawling. So
# before taking a slot, wait while SIMLOCK_HEAVY_MAX (default 2) slots are already held across the build and simulator
# locks together, up to SIMLOCK_HEAVY_WAIT seconds (default 1800), then go ahead so nothing starves.
# (Load average was tried first and dropped: macOS counts I/O waits, so it stayed over 100 with two jobs.)
HEAVY_MAX="${SIMLOCK_HEAVY_MAX:-2}"
HEAVY_WAIT="${SIMLOCK_HEAVY_WAIT:-1800}"
heavy_held() {
    local n=0 d pid
    for d in /tmp/paintapp-simlock/slot.* /tmp/paintapp-buildlock/slot.* /tmp/paintapp-buildlock-debug/slot.*; do
        [ -f "$d/pid" ] || continue
        pid=$(cat "$d/pid" 2>/dev/null)
        [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && n=$((n + 1))
    done
    echo "$n"
}
# **A timed run has the Mac to itself** (Dec 8: playcheck's Release latency run went on beside a Release build at 2 %
# idle — two jobs, inside the cap, and every figure it took void). A run with SIMLOCK_TIMING=1 waits until no other
# build or test holds a slot, and while it holds one every other job waits (same SIMLOCK_HEAVY_WAIT bound).
timing_held() {
    local d pid
    for d in /tmp/paintapp-simlock/slot.* /tmp/paintapp-buildlock/slot.* /tmp/paintapp-buildlock-debug/slot.*; do
        [ -f "$d/timing" ] && [ -f "$d/pid" ] || continue
        pid=$(cat "$d/pid" 2>/dev/null)
        [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && return 0
    done
    return 1
}
# A timed class run on a simulator is a timing run whether or not its caller set SIMLOCK_TIMING (old worktree copies of
# playcheck.sh do not), so main's copy recognises them by name.
TIMED_CLASSES='PlaycheckGate|UndoAtRest|EffectSwitchSettle|ToolLatency|FirstFiveMinutes|HideScene|PerfBaseline|Bench'
if [ "${SIMLOCK_TIMING:-0}" != 1 ] && [[ " $* " == *"platform=iOS Simulator"* ]] && [[ " $* " == *" test"* ]] \
   && [[ " $* " =~ only-testing:[^\ ]*($TIMED_CLASSES) ]]; then
    SIMLOCK_TIMING=1; echo "simlock: timed class in the run — it gets the Mac to itself" >&2
fi
# **Memory decides the second job (Dec 9).** Two builds inside the cap still left the Mac at 2 % idle, 61 % system time,
# 4.6 GiB swapped and 181 MB free: a Release and a Debug compile together do not fit in 16 GiB beside the simulators. So a
# second heavy job starts only while the kernel's memory pressure is normal (kern.memorystatus_vm_pressure_level 1), and
# the starvation bound below never overrides a warn/critical level.
pressure() { sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo 1; }
hw=0
while [ "$HEAVY_MAX" -gt 0 ]; do
    h=$(heavy_held)
    if [ "${SIMLOCK_TIMING:-0}" = 1 ]; then
        [ "$h" -eq 0 ] && break
    elif ! timing_held; then
        [ "$h" -eq 0 ] && break
        [ "$h" -lt "$HEAVY_MAX" ] && [ "$(pressure)" -le 1 ] && break
    fi
    if [ "$hw" -ge "$HEAVY_WAIT" ] && [ "$(pressure)" -le 1 ]; then
        echo "simlock: still $h heavy jobs after ${hw}s; going ahead" >&2; break
    fi
    [ $((hw % 60)) -eq 0 ] && echo "simlock: $h builds/tests already running (cap $HEAVY_MAX, memory pressure $(pressure)), waiting" >&2
    sleep 5; hw=$((hw + 5))
done

waited=0
while :; do
    reap_stale
    for i in $(seq 1 "$SLOTS"); do
        if mkdir "$LOCK_ROOT/slot.$i" 2>/dev/null; then
            held="$LOCK_ROOT/slot.$i"
            echo "$$" > "$held/pid"
            [ "${SIMLOCK_TIMING:-0}" = 1 ] && touch "$held/timing"
            date +%s > "$held/since"
            break
        fi
    done
    [ -n "$held" ] && break

    if [ "$TIMEOUT" -gt 0 ] && [ "$waited" -ge "$TIMEOUT" ]; then
        echo "simlock: no slot after ${waited}s (${SLOTS} in use)" >&2
        exit 75
    fi
    # Poll at 1 s, not 5: the timeout is checked once per iteration, so a coarser sleep silently
    # rounds SIMLOCK_TIMEOUT up to the sleep interval and a short timeout can never fire at all.
    [ $((waited % 60)) -eq 0 ] && echo "simlock: all $SLOTS slots busy, waiting…" >&2
    sleep 1
    waited=$((waited + 1))
done

echo "simlock: acquired $(basename "$held") after ${waited}s" >&2

# **A fresh simulator's media analysis is switched off before the run** (Dec 8: a new iPad simulator's
# mediaanalysisd took 2 cores for its first ~15 min and left the Mac at 0.5 % idle with only two heavy jobs held,
# so the heavy-job cap could not see it). Disabling is persistent in the simulator, so it costs one boot per device.
pre_udid=""
for a in "$@"; do
    if [[ "$a" =~ id=([0-9A-Fa-f-]{36}) ]]; then pre_udid="${BASH_REMATCH[1]}"; fi
done
# Disposable serial workers only. At bootstatus the simulator may already have downloaded
# a GiB of assets. Remove those jobs inside the guest as soon as launchd starts. An erased
# guest loses its overrides, so check each boot. Never infer ownership from a device name.
slim_worker() {
    local id=$1 job jobs
    xcrun simctl boot "$id" || return 1
    for job in com.apple.mobileassetd com.apple.mediaanalysisd com.apple.photoanalysisd com.apple.mediaanalysisd.service; do
        xcrun simctl spawn "$id" launchctl disable "user/foreground/$job" || return 1
        # An already disabled job is absent on subsequent boots.
        xcrun simctl spawn "$id" launchctl bootout "user/foreground/$job" 2>/dev/null || :
    done
    xcrun simctl bootstatus "$id" >/dev/null || return 1
    jobs=$(xcrun simctl spawn "$id" launchctl list) || return 1
    ! grep -Eq '[[:space:]]com\.apple\.(mobileassetd|mediaanalysisd(\.service)?|photoanalysisd)$' <<< "$jobs"
}

if [ -n "${SIMLOCK_DISPOSABLE_UDID:-}" ]; then
    if [[ "$1" != xcodebuild || "${2:-}" != test-without-building || -n "${SHIP_EVIDENCE:-}" ||
          " $* " != *" -parallel-testing-enabled NO "* || "${SIMLOCK_KEEP_BOOTED:-0}" == 1 ||
          "$pre_udid" != "$SIMLOCK_DISPOSABLE_UDID" ]] ||
       ! xcrun simctl list devices | grep -E "^[[:space:]]*paint-worker-[^ ]+ \($pre_udid\) \(Shutdown\)[[:space:]]*$" >/dev/null; then
        echo "simlock: expected serial worker tests on a matching shutdown paint-worker-… destination" >&2
        exit 64
    fi
    slim_worker "$pre_udid" || {
        echo "simlock: disposable simulator setup failed" >&2
        xcrun simctl shutdown "$pre_udid" 2>/dev/null
        exit 1
    }
elif [ -n "$pre_udid" ] && [ "${SIMLOCK_KEEP_ANALYSIS:-0}" != 1 ]; then
    mark="$HOME/Library/Developer/CoreSimulator/Devices/$pre_udid/.paintapp-analysis-off"
    if [ ! -e "$mark" ] && xcrun simctl bootstatus "$pre_udid" -b >/dev/null 2>&1; then
        for svc in com.apple.mediaanalysisd com.apple.photoanalysisd com.apple.mediaanalysisd.service; do
            xcrun simctl spawn "$pre_udid" launchctl disable "user/foreground/$svc" >/dev/null 2>&1
            xcrun simctl spawn "$pre_udid" launchctl disable "system/$svc" >/dev/null 2>&1
        done
        lpid=$(pgrep -f "Devices/$pre_udid/data/var/run/launchd_bootstrap.plist" | head -1)
        [ -n "$lpid" ] && pkill -P "$lpid" -x mediaanalysisd; [ -n "$lpid" ] && pkill -P "$lpid" -x photoanalysisd
        touch "$mark" && echo "simlock: media analysis off in $pre_udid" >&2
    fi
fi
"$@"
status=$?

# **A test run leaves its simulator shut down** (owner, Dec 7: *"why are 6 simulators allowed to run at the same time,
# last i checked there was locks for this"*). The slots bound running commands, but a simulator stays booted after its
# run ends: with a worker's own simulator each, seven sat booted at once — 25 GB of swap, free disk 90 → 11 GiB, and
# every timing run beside them at 0 % idle. So the simulator a test command named goes down with the slot, and booted
# simulators can never outnumber the slots. A caller that runs many timed passes back to back and wants the device warm
# sets SIMLOCK_KEEP_BOOTED=1. Builds are left alone (they boot nothing).
udid=""
is_test=0
for a in "$@"; do
    case "$a" in
        test|test-without-building) is_test=1 ;;
    esac
    if [[ "$a" =~ id=([0-9A-Fa-f-]{36}) ]]; then udid="${BASH_REMATCH[1]}"; fi
done
if [ "$is_test" = 1 ] && [ -n "$udid" ] && [ "${SIMLOCK_KEEP_BOOTED:-0}" != 1 ] \
   && xcrun simctl list devices 2>/dev/null | grep -q "($udid) (Booted)"; then
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 && echo "simlock: shut down simulator $udid" >&2
    # Its own simulator's dead app containers and symbol cache: junk every run adds (owner, Dec 8: "one simulator costs
    # 20GB … is that even normal?" — no: fresh is ~1.4 GiB, ours reached 5-7 GiB, 2-4 GiB of it these two caches).
    dev="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Caches"
    rm -rf "$dev/com.apple.containermanagerd/Dead" "$dev/com.apple.coresymbolicationd"
fi

release
exit $status
