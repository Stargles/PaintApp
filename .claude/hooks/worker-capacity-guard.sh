#!/bin/bash
# worker-capacity-guard — PreToolUse on Agent and start_session.
# Refuses to start another worker when the Mac cannot take one (owner, Dec 7: "instead of saving
# memories did you make practical solutions, like locks or refusals"). On Dec 7 ten workers ran
# against the three-in-flight rule: seven booted simulators, load 213, 25 GB swap, disk 90 -> 11 GiB,
# and every timing taken that night was void. A remembered rule did not stop it; this does.
#
# Read-only. Fails open: a check that errors is skipped, never a reason to refuse.
# Read-only helper agents (Explore, web-fetch, Plan, claude-code-guide, statusline-setup) are exempt.
# Limits come from docs/TESTING.md / CLAUDE.md: three items in flight, booted sims <= simlock slots,
# aim 10 GiB free disk.

input=$(cat)
echo "$(date +%FT%T) fired $(printf %s "$input" | head -c 200)" >> /tmp/worker-capacity-guard.log
tool=$(printf '%s' "$input" | python3 -c 'import json,sys
try: d=json.load(sys.stdin)
except Exception: d={}
ti=d.get("tool_input") or {}
print(d.get("tool_name",""), ti.get("subagent_type") or "", sep="\t")' 2>/dev/null)
name=${tool%%$'\t'*}
stype=${tool#*$'\t'}
case "$stype" in
    Explore|web-fetch|Plan|claude-code-guide|statusline-setup) exit 0 ;;
esac

MAX_WORKERS=3   # CLAUDE.md: at most three items in flight. Change it here, in a commit, not per call.
SLOTS=$(ls -d /tmp/paintapp-simlock/slot.* 2>/dev/null | wc -l | tr -d ' ')
[ "${SLOTS:-0}" -gt 0 ] 2>/dev/null || SLOTS=2
reasons=()

# 1. Booted simulators beyond the simlock slots.
booted=$(xcrun simctl list devices booted 2>/dev/null | grep -c '(Booted)')
if [ -n "$booted" ] && [ "$booted" -gt "$SLOTS" ]; then
    reasons+=("$booted simulators booted (simlock slots: $SLOTS)")
fi

# 2. Workers in flight = distinct worktrees running a real xcodebuild (a -base, -main or -bXXXX A/B worktree counts with its worker).
workers=$(for p in $(pgrep -f '^/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild' 2>/dev/null); do
              lsof -a -d cwd -p "$p" -Fn 2>/dev/null | sed -n 's/^n//p'
          done | grep '/PaintWork/PaintApp-' | sed -E 's/-(base|main|b[0-9a-f]{3,})$//' | sort -u)
nworkers=$(printf '%s' "$workers" | grep -c .)
if [ "$nworkers" -ge "$MAX_WORKERS" ]; then
    reasons+=("$nworkers workers building/testing (cap $MAX_WORKERS): $(printf '%s' "$workers" | sed 's#.*/PaintApp-##' | tr '\n' ' ')")
fi

# 3. Memory pressure (swap size itself is sticky on macOS, so use the kernel's free-memory level).
level=$(sysctl -n kern.memorystatus_level 2>/dev/null)
if [ -n "$level" ] && [ "$level" -lt 20 ] 2>/dev/null; then
    reasons+=("memory pressure: kern.memorystatus_level=$level% (< 20%)")
fi

# 4. CPU load.
ncpu=$(sysctl -n hw.ncpu 2>/dev/null)
load1=$(sysctl -n vm.loadavg 2>/dev/null | awk '{print int($2)}')
if [ -n "$ncpu" ] && [ -n "$load1" ] && [ "$load1" -gt $((ncpu * 3)) ] 2>/dev/null; then
    reasons+=("load average $load1 on $ncpu cores")
fi

# 5. Free disk.
freeg=$(df -g ~ 2>/dev/null | tail -1 | awk '{print $4}')
if [ -n "$freeg" ] && [ "$freeg" -lt 10 ] 2>/dev/null; then
    reasons+=("free disk ${freeg} GiB (< 10)")
fi

[ ${#reasons[@]} -eq 0 ] && exit 0

msg="worker-capacity-guard refused $name: $(printf '%s; ' "${reasons[@]}" | sed 's/; $//'). Do not start another worker: wait for one to finish (a background wait of <= 50 min), shut down idle simulators by UDID, or free disk, then retry. Never work around this guard."
python3 -c 'import json,sys
print(json.dumps({"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":sys.argv[1]}}))' "$msg"
exit 0
