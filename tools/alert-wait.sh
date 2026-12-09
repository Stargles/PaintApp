#!/bin/bash
# The orchestrator's wake-up on tools/pm-watch.py alerts (Dec 8, owner: "you should have got notified that mac is
# overloaded … and didnt"). pm-watch wrote OVERLOAD at 18:06 but nothing was waiting on the log. Run this as a
# background command; it exits — and so wakes the orchestrator — on the first new alert (FIXED and WATCH lines are
# informational and do not wake), or at the deadline (default 45 min, under the 1-h cache). The Stop hook in
# .claude/hooks/orchestrator-counters.py refuses to end a turn while builds or tests run and this is not waiting.
LOG=/tmp/paintapp-alerts.log
PIDFILE=/tmp/paintapp-alert-wait.pid
DEADLINE=${1:-2700}
# ALERT_WAIT_IGNORE=<regex>: lines that cannot be acted on now (each wake costs usage, owner Dec 8) do not wake.
echo $$ > "$PIDFILE"
touch "$LOG"
start=$(wc -l < "$LOG")
end=$(( $(date +%s) + DEADLINE ))
while [ "$(date +%s)" -lt "$end" ]; do
    new=$(tail -n +"$((start + 1))" "$LOG" | grep -v -E '^[0-9-]+ [0-9:]+ (WATCH|FIXED|OVERLOAD cleared|CACHE)' | grep -v -E "${ALERT_WAIT_IGNORE:-^\$}")
    if [ -n "$new" ]; then echo "$new"; rm -f "$PIDFILE"; exit 0; fi
    sleep 20
done
echo "alert-wait: no alert in $((DEADLINE / 60)) min"
rm -f "$PIDFILE"
