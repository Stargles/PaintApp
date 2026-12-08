#!/bin/bash
# PreToolUse hook on Bash: a build reaches the owner's iPad only through tools/install-ipad.sh, which runs
# tools/ship-gate.sh first (owner, Dec 8: the ship bar). Refuses a command typed by an agent that installs an app on
# a device with devicectl, or runs the retired ~/PaintApp/deploy/deploy.sh. Scripts that install their own test or
# fixture apps (ipad-test.sh, ab-ipad.sh, resign.sh) call devicectl inside themselves and are not seen here.
input=$(cat)
command=$(printf '%s' "$input" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get("command",""))' 2>/dev/null)
if printf '%s' "$command" | grep -qE 'devicectl[^|;&]*install[[:space:]]+app|deploy/deploy\.sh'; then
    echo "REFUSED by .claude/hooks/ship-gate-guard.sh: a build goes to the iPad only through tools/install-ipad.sh <PaintSoftware.app>, which refuses unless tools/ship-gate.sh <sha> is green (docs/DEVICE.md \"The ship gate\")." >&2
    exit 2
fi
exit 0
