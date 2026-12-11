#!/bin/bash
# The orchestrator's wake-up on tools/pm-watch.py alerts (Dec 8, owner: "you should have got notified that mac is
# overloaded … and didnt"). pm-watch wrote OVERLOAD at 18:06 but nothing was waiting on the log. Run this as a
# background command; it exits — and so wakes the orchestrator — on the first new alert (FIXED and WATCH lines are
# informational and do not wake), or at the deadline (default 45 min, under the 1-h cache). The Stop hook in
# /Users/juliapark/Desktop/Kevin.P/PaintSoftware/tools/orchestrator/orchestrator-counters.py refuses to end a turn while builds or tests run and this is not waiting.
LOG=/tmp/paintapp-alerts.log
PIDFILE=/tmp/paintapp-alert-wait.pid
DEADLINE=${1:-2700}
# ALERT_WAIT_IGNORE=<regex>: lines that cannot be acted on now (each wake costs usage, owner Dec 8) do not wake.
echo $$ > "$PIDFILE"
touch "$LOG"
start=$(wc -l < "$LOG")
end=$(( $(date +%s) + DEADLINE ))
HERE=$(cd "$(dirname "$0")" && pwd)
while [ "$(date +%s)" -lt "$end" ]; do
    # The watcher must be alive whenever the orchestrator waits (Dec 8: a dead watcher means no alert ever comes).
    if ! kill -0 "$(cat /tmp/paintapp-pm-watch.pid 2>/dev/null)" 2>/dev/null; then
        nohup python3 "$HERE/pm-watch.py" >/dev/null 2>&1 &
        echo "$(date '+%F %T') FIXED pm-watch was not running; restarted by alert-wait" >> "$LOG"
        sleep 3
    fi
    fresh=$(tail -n +"$((start + 1))" "$LOG")
    # OWNERSTEP (the resigner's FAIL verdict: Xcode signed out, Dec 10) always wakes, like TOUCHID.
    # TOUCHID always wakes, whatever ALERT_WAIT_IGNORE says (owner, Dec 9: "you never told me" — the push to his phone
    # is the orchestrator's job the moment an iPad run starts).
    # A SUSTAINED overload (30 min or more) always wakes too, whatever ALERT_WAIT_IGNORE says (owner, Dec 9 ~11 pm: "the
    # mac has been overloaded and things have been backlogged for hours. Did you notice this?" — an ignore regex written
    # to skip our own short build spikes hid 2 h of swap thrash from one oversized test run). ALERT_WAIT_SUSTAINED_MIN
    # (default 30) raises the bar only after the orchestrator has judged a known overload (Dec 10).
    new=$( { echo "$fresh" | grep -E '^[0-9-]+ [0-9:]+ (TOUCHID|OWNERSTEP)'
             echo "$fresh" | awk -v n="${ALERT_WAIT_SUSTAINED_MIN:-30}" '$3=="OVERLOAD" && $4=="for" && $5+0>=n'
             echo "$fresh" | grep -v -E '^[0-9-]+ [0-9:]+ (WATCH|FIXED|OVERLOAD cleared|TOUCHID|OWNERSTEP|OVERLOAD for ([3-9][0-9]|[0-9]{3,}) min)' | grep -v -E "${ALERT_WAIT_IGNORE:-^\$}"; } | grep . )
    if [ -n "$new" ]; then echo "$new"; rm -f "$PIDFILE"; exit 0; fi
    sleep 5
done
echo "alert-wait: no alert in $((DEADLINE / 60)) min"
rm -f "$PIDFILE"
