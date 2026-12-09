#!/bin/bash
# Shut down every booted simulator that no test is using, so booted simulators never pile up past the
# simlock slots (owner, Dec 7: "why are 6 simulators allowed to run at the same time, last i checked there was
# locks for this"; then "this is like the 7th time in 30m that you had to change something with simulators").
#
# Why a reaper and not only simlock: simlock (since 38427530) shuts a test's simulator down when the test ends,
# but a worktree branched earlier runs its own older copy, and a worker can boot a simulator outside any lock.
# One process here enforces the limit for every tree, whatever copy it carries, and no worker has to be told.
#
# A simulator is IN USE, and left alone, while any of these hold:
#   - a real xcodebuild (not a simlock waiter) runs `test` or `test-without-building` against its UDID;
#   - a process runs from inside it (an app, the UI-test runner, `simctl spawn`, a drive-it session);
#   - any simctl/xcrun command names its UDID (install, launch, io screenshot, boot …);
#   - it booted less than GRACE seconds ago (boot → install → launch).
# Otherwise it is idle. Idle on two checks in a row (INTERVAL apart) → `simctl shutdown <udid>`. The next
# `xcodebuild test` boots it again by itself; a builds-only phase never needs it booted.
#
#   tools/sim-reaper.sh            # loop forever (the orchestrator runs it in the background)
#   tools/sim-reaper.sh --once     # one pass, then exit (idle counts start fresh, so it only reports)
#   tools/sim-reaper.sh --dry-run  # loop, log what it would shut down, shut nothing
# Log: /tmp/paintapp-sim-reaper.log. A second copy refuses to start (pid file /tmp/paintapp-sim-reaper.pid).
# It never kills a process, never touches the iPad and never deletes a simulator.

INTERVAL="${SIMREAPER_INTERVAL:-20}"
GRACE="${SIMREAPER_GRACE:-180}"
LOG=/tmp/paintapp-sim-reaper.log
PIDFILE=/tmp/paintapp-sim-reaper.pid
once=0; dry=0
for a in "$@"; do
    case "$a" in
        --once) once=1 ;;
        --dry-run) dry=1 ;;
        *) echo "usage: $0 [--once] [--dry-run]" >&2; exit 64 ;;
    esac
done

if [ "$once" = 0 ]; then
    if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null; then
        echo "sim-reaper: already running as pid $(cat "$PIDFILE")" >&2; exit 0
    fi
    echo $$ > "$PIDFILE"
    trap 'rm -f "$PIDFILE"; exit 0' INT TERM EXIT
fi

log() { echo "$(date '+%F %T') $*" | tee -a "$LOG" >&2; }

# etime ([[dd-]hh:]mm:ss) → seconds
etime_s() {
    local t="$1" d=0 h=0 m=0 s=0
    if [[ "$t" == *-* ]]; then d="${t%%-*}"; t="${t#*-}"; fi
    IFS=: read -r a b c <<< "$t"
    if [ -n "$c" ]; then h=$a; m=$b; s=$c; else m=$a; s=$b; fi
    echo $(( 10#$d*86400 + 10#$h*3600 + 10#$m*60 + 10#$s ))
}

# Idle counts as "udid:count" lines (macOS ships bash 3.2: no associative arrays).
idle_seen=""
idle_get() { local v; v=$(grep "^$1:" <<< "$idle_seen" | cut -d: -f2); echo "${v:-0}"; }
idle_set() { idle_seen=$(grep -v "^$1:" <<< "$idle_seen"; [ -n "$2" ] && echo "$1:$2"); }
in_use_reason() {
    local u="$1" procs="$2"
    # a real xcodebuild running a test against it
    if grep -E "/usr/bin/xcodebuild .*(^| )(test|test-without-building)( |$)" <<< "$procs" | grep -q "id=$u"; then
        echo "xcodebuild test"; return; fi
    # a run queued on it: simlock.sh still waiting for its slot or timing hold, or playcheck's footprint sampler
    # (Dec 9: playcheck boots first, then waits in SIMLOCK_TIMING; reaping it then lost the sampler's backboardd)
    if grep -E "(simlock\.sh|sim-footprint-sampler\.sh)" <<< "$procs" | grep -q "$u"; then
        echo "queued run"; return; fi
    # anything running inside it (apps, test runner, spawned tools), launchd_sim and its daemons aside
    if grep -F "/Devices/$u/data/Containers/" <<< "$procs" | grep -q .; then echo "app running"; return; fi
    # a simctl / xcrun command naming it
    if grep -E "(simctl|xcrun|devicectl|xctrace)" <<< "$procs" | grep -v "launchd_sim" | grep -q "$u"; then
        echo "simctl command"; return; fi
    # booted recently
    local et; et=$(grep -F "launchd_sim /" <<< "$procs" | grep -F "/Devices/$u/" | awk '{print $2}' | head -1)
    if [ -n "$et" ] && [ "$(etime_s "$et")" -lt "$GRACE" ]; then echo "booted ${et} ago"; return; fi
    echo ""
}

pass() {
    local booted procs u name why
    booted=$(xcrun simctl list devices booted 2>/dev/null | grep -E '\(Booted\)' \
        | sed -E 's/^ *(.*) \(([0-9A-F-]{36})\) \(Booted\).*/\2 \1/')
    [ -n "$booted" ] || { idle_seen=""; return; }
    procs=$(ps -axo pid=,etime=,command=)
    while read -r u name; do
        [ -n "$u" ] || continue
        why=$(in_use_reason "$u" "$procs")
        if [ -n "$why" ]; then
            [ "$once" = 1 ] && log "in use ($why): $name ($u)"
            idle_set "$u" ""
            continue
        fi
        n=$(( $(idle_get "$u") + 1 )); idle_set "$u" "$n"
        if [ "$n" -ge 2 ]; then
            if [ "$dry" = 1 ]; then
                log "would shut down idle $name ($u)"
            elif xcrun simctl shutdown "$u" >/dev/null 2>&1; then
                log "shut down idle $name ($u)"
            else
                log "shutdown failed for $name ($u)"
            fi
            idle_set "$u" ""
        elif [ "$once" = 1 ] || [ "$dry" = 1 ]; then
            log "idle: $name ($u)"
        fi
    done <<< "$booted"
}

if [ "$once" = 1 ]; then pass; exit 0; fi
log "started (interval ${INTERVAL}s, grace ${GRACE}s$( [ "$dry" = 1 ] && echo ', dry run'))"
while :; do pass; sleep "$INTERVAL" & wait $!; done   # wait, so TERM ends it at once (a plain sleep defers the trap)
