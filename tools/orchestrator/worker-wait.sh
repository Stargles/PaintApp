#!/bin/bash
# Wait in the FOREGROUND for this session's background tasks (owner, Dec 9: "please fix these messages wasting your
# context" — every turn a worker ends sends the orchestrator a note). Returns when any background task ends, or after
# WAIT_S (default 540 s, under the Bash tool's 600 s cap). Call it with timeout 600000; repeat until you have a
# result or a red; end your turn only to report one. Prints the tasks still running.
HERE=$(cd "$(dirname "$0")" && pwd)
WAIT_S=${WAIT_S:-540}
start=$(python3 "$HERE/worker-tasks.py" "$PPID" | cut -f1 | sort)
# Inbox (Dec 9 ~11 pm): a session worker loops here inside ONE turn, so an orchestrator message queues until the turn
# ends — hours, for a long run (the ship worker's 2.5-h overload could not be corrected). The orchestrator writes
# /tmp/paintapp-inbox/<claude pid>; any ancestor's file is printed and consumed at once.
inbox() {
    local q=$$ f
    for _ in 1 2 3 4 5 6 7 8; do
        q=$(ps -o ppid= -p "$q" 2>/dev/null | tr -d ' '); [ -z "$q" ] || [ "$q" = 1 ] && return 1
        f=/tmp/paintapp-inbox/$q
        if [ -s "$f" ]; then echo "worker-wait: MESSAGE FROM THE ORCHESTRATOR — act on it now:"; cat "$f"; mv "$f" "$f.read.$(date +%s)"; return 0; fi
    done; return 1
}
inbox && exit 0
[ -z "$start" ] && { echo "worker-wait: no background tasks running — act on your results"; exit 0; }
end=$((SECONDS + WAIT_S))
while [ $SECONDS -lt $end ]; do
    sleep 10
    inbox && exit 0
    now=$(python3 "$HERE/worker-tasks.py" "$PPID" | cut -f1 | sort)
    gone=$(comm -23 <(echo "$start") <(echo "$now"))
    if [ -n "$gone" ]; then echo "worker-wait: background task(s) ended: $gone — read their output"; break; fi
done
[ $SECONDS -ge $end ] && echo "worker-wait: ${WAIT_S}s passed, nothing ended — call me again"
echo "still running:"; python3 "$HERE/worker-tasks.py" "$PPID" | cut -f1,3 | sed 's/^/  /'
