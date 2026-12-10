#!/bin/bash
# **The ship bar's simulator pieces (owner, Dec 9): the full UI suite (a) and the fast tier (e) run on an iPad 9
# simulator of your own**, filed for tools/ship-gate.sh — FirstFive (c) and the timed sweep (d) stay on the iPad
# (tools/ipad-test.sh), playcheck (b) is tools/playcheck.sh.
#
#   CONFIG=Release SHIP_EVIDENCE=full-ui      tools/sim-ship-test.sh <udid> full
#   CONFIG=Debug   SHIP_EVIDENCE=fast-debug   tools/sim-ship-test.sh <udid> fast
#   CONFIG=Release SHIP_EVIDENCE=fast-release tools/sim-ship-test.sh <udid> fast
#
# <udid> must be an iPad (9th generation) simulator — the owner's device class (docs/TESTING.md: the owner's
# 1080×810 premises fail on the 13" one). `full` is every test outside the fast tier less tools/ship-skips.txt (the tests that write
# Photos stay declared skips on every destination, so (a)'s count rule is one rule), in parallel clones as the scheme
# carries, two at a time; the simulator is shut down and erased first (its own device only — never `shutdown all`). `fast` is the
# fast tier of docs/TESTING.md, serial. PAINT_TEST_ORIENTATION (landscape, the default — the owner's 1080×810 — or
# portrait) is handed to the runner as TEST_RUNNER_PAINT_TEST_ORIENTATION; PaintUITestCase starts every UI test in it,
# and the meta's destination names it (the gate requires landscape for `full`).
# The compile holds a tools/buildlock.sh slot, the run a tools/simlock.sh slot. Result and log: build/sim-ship/<mode>/
# in this tree, replaced every run. Exit: 0 green, 1 build or test failure, 64 usage. Sandbox off. bash 3.2.
set -u -o pipefail

TREE=$(cd "$(dirname "$0")/.." && pwd)
UDID=${1:-}; MODE=${2:-}
CONFIG=${CONFIG:-Release}
ORIENT=${PAINT_TEST_ORIENTATION:-landscape}
say() { echo "sim-ship-test: $*" >&2; }
[ -n "$UDID" ] && { [ "$MODE" = full ] || [ "$MODE" = fast ]; } \
    || { say "usage: CONFIG=Release|Debug [SHIP_EVIDENCE=<name>] tools/sim-ship-test.sh <udid> full|fast"; exit 64; }
case $CONFIG in Debug|Release) ;; *) say "CONFIG must be Debug or Release"; exit 64 ;; esac
case $ORIENT in landscape|portrait) ;; *) say "PAINT_TEST_ORIENTATION must be landscape or portrait"; exit 64 ;; esac
TYPE=$(xcrun simctl list devices -j | python3 -c "
import json, sys
for runtime, devices in json.load(sys.stdin)['devices'].items():
    for d in devices:
        if d['udid'] == sys.argv[1]: print(d.get('deviceTypeIdentifier', ''))" "$UDID")
[ "$TYPE" = com.apple.CoreSimulator.SimDeviceType.iPad-9th-generation ] \
    || { say "REFUSE: $UDID is not an iPad (9th generation) simulator (${TYPE:-no such device})"; exit 64; }

OUT=$TREE/build/sim-ship/$MODE
DD=$TREE/build/DerivedData-ship-$CONFIG
rm -rf "$OUT"; mkdir -p "$OUT"
LOG=$OUT/xcodebuild.log
XCRESULT=$OUT/result.xcresult
DEST="platform=iOS Simulator,id=$UDID"

ARGS=()
ALL=$(ls "$TREE"/PaintSoftwareUITests/*.swift)
FAST=$(echo "$ALL" | grep -E "LogicTests\.swift$|CharacterizationTests\.swift$|/PerfBaselineTests\.swift$")
if [ "$MODE" = fast ]; then
    FILES=$FAST
    for f in $FILES; do ARGS+=("-only-testing:PaintSoftwareUITests/$(basename "$f" .swift)"); done
    ARGS+=(-parallel-testing-enabled NO)
else
    # The UI suite is every class outside the fast tier (orchestrator, Dec 9: orientation cannot change a logic test,
    # and (e) runs those) — on two clones, so the Mac stays usable (four held 16 GB of swap for 2.5 h).
    FILES=$(echo "$ALL" | grep -vxF "$FAST")
    ARGS+=(-only-testing:PaintSoftwareUITests)
    for f in $FAST; do ARGS+=("-skip-testing:PaintSoftwareUITests/$(basename "$f" .swift)"); done
    ARGS+=(-parallel-testing-worker-count 2)
fi
STATIC=$(cat $FILES | grep -cE "^[[:space:]]*(@[A-Za-z]+[[:space:]]+)*(override[[:space:]]+)?func[[:space:]]+test[A-Za-z0-9_]*\(\)")
if [ "$MODE" = full ]; then
    for s in $(grep -vE '^[[:space:]]*(#|$)' "$TREE/tools/ship-skips.txt" | awk '{print $1}'); do
        ARGS+=("-skip-testing:PaintSoftwareUITests/$s"); STATIC=$((STATIC - 1))
    done
fi

say "building $CONFIG for $UDID at $(git -C "$TREE" rev-parse --short=8 HEAD) — log $LOG"
START=$SECONDS
(cd "$TREE" && tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware \
    -configuration "$CONFIG" -destination "$DEST" -derivedDataPath "$DD" ONLY_ACTIVE_ARCH=YES) > "$LOG" 2>&1 \
    || { tail -30 "$LOG" >&2; say "build failed — $LOG"; exit 1; }
say "built in $((SECONDS - START))s; running $MODE ($STATIC tests static)"
if [ "$MODE" = full ]; then
    xcrun simctl shutdown "$UDID" >/dev/null 2>&1
    xcrun simctl erase "$UDID" || { say "could not erase $UDID"; exit 1; }
fi
START=$SECONDS
(cd "$TREE" && TEST_RUNNER_PAINT_TEST_ORIENTATION=$ORIENT tools/simlock.sh xcodebuild test-without-building \
    -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration "$CONFIG" -destination "$DEST" \
    -derivedDataPath "$DD" -resultBundlePath "$XCRESULT" "${ARGS[@]}") >> "$LOG" 2>&1
TEST_S=$((SECONDS - START))

FINAL=1
if [ -d "$XCRESULT" ]; then
    xcrun xcresulttool get test-results summary --path "$XCRESULT" > "$OUT/summary.json" 2>/dev/null
    python3 - "$OUT/summary.json" "$STATIC" <<'EOF' && FINAL=0
import json, sys
s = json.load(open(sys.argv[1]))
keys = ['result', 'totalTestCount', 'passedTests', 'failedTests', 'skippedTests']
print('xcresult: ' + '  '.join('%s=%s' % (k, s.get(k)) for k in keys) + '  static=' + sys.argv[2])
for f in s.get('testFailures', []):
    print('  FAILED %s: %s' % (f.get('testIdentifierString'), (f.get('failureText') or '').strip().splitlines()[0][:200]
                               if (f.get('failureText') or '').strip() else ''))
sys.exit(0 if s.get('totalTestCount') == int(sys.argv[2]) and not s.get('failedTests') else 1)
EOF
else
    say "no result bundle — $LOG"
fi
say "test ${TEST_S}s, exit $FINAL"
source "$TREE/tools/ship-evidence.sh"
ship_record "$TREE" "$XCRESULT" "$CONFIG" "simulator:$UDID:iPad-9th-generation:$ORIENT" \
    "$FINAL" "$MODE ${ARGS[*]:0:3}" "$LOG"
exit $FINAL
