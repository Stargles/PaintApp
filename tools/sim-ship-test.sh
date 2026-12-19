#!/bin/bash
# **The ship bar's simulator pieces (owner, Dec 9): the full UI suite (a) and the fast tier (e) run on an iPad 9
# simulator of your own**, filed for tools/ship-gate.sh. The iPad timing pieces run through tools/ipad-test.sh.
# Playcheck (b) runs through tools/playcheck.sh.
#
#   CONFIG=Release SHIP_EVIDENCE=full-ui      tools/sim-ship-test.sh <udid> full
#   CONFIG=Release SHIP_EVIDENCE=ui-rerun     tools/sim-ship-test.sh <udid> rerun   # reviewed plan in docs/DEVICE.md
#   CONFIG=Debug   SHIP_EVIDENCE=fast-debug   tools/sim-ship-test.sh <udid> fast
#   CONFIG=Release SHIP_EVIDENCE=fast-release tools/sim-ship-test.sh <udid> fast
#
# <udid> must be an iPad (9th generation) simulator — the owner's device class (docs/TESTING.md: the owner's
# 1080×810 premises fail on the 13" one). `full` selects the simulator correctness suite in two clones.
# It erases its own simulator before the run. `fast` selects the serial fast tier. `bench` selects opt-in
# benches, serial with the timing lock. See tools/ship-test-selection.py for the partition.
# PAINT_TEST_ORIENTATION (landscape, the default — the owner's 1080×810 — or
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
usage() { say "usage: CONFIG=Release|Debug [SHIP_EVIDENCE=<name>] tools/sim-ship-test.sh <udid> full|fast|bench|rerun"; exit 64; }
[ -n "$UDID" ] || usage
case $MODE in full|fast|bench|rerun) ;; *) usage ;; esac
if [ "$MODE" = bench ] && [ -n "${SHIP_EVIDENCE:-}" ]; then
    say "bench is opt-in and cannot file ship evidence"; exit 64
fi
HEAD_SHA=$(git -C "$TREE" rev-parse HEAD) || exit 1
check_ui_source() {
    case "${SHIP_EVIDENCE:-}" in full-ui|ui-rerun) ;; *) return ;; esac
    local changes
    changes=$(git -C "$TREE" status --porcelain -- PaintSoftware PaintSoftwareUITests PaintSoftware.xcodeproj tools) || exit 1
    [ -z "$changes" ] && [ "$(git -C "$TREE" rev-parse HEAD)" = "$HEAD_SHA" ] || {
        say "REFUSE: UI build inputs changed or uncommitted"; exit 1
    }
}
check_ui_source
REVIEW=""
LABEL=$MODE
if [ "$MODE" = rerun ]; then
    [ "${SHIP_EVIDENCE:-}" = ui-rerun ] && [ "$CONFIG:$ORIENT" = Release:landscape ] || usage
    REVIEW=${SHIP_DIR:-$HOME/PaintWork/ship-${HEAD_SHA:0:8}}/ui-rerun.txt
    LABEL="rerun $(git -C "$TREE" hash-object "$REVIEW")" || exit 1
fi
PLAN=$(python3 "$TREE/tools/ship-test-selection.py" "$MODE" "$REVIEW") || exit 64
STATIC=""
ARGS=()
while IFS= read -r item; do
    if [ -z "$STATIC" ]; then STATIC=$item; else ARGS+=("$item"); fi
done <<< "$PLAN"
TIMING=${SIMLOCK_TIMING:-0}
case $MODE in
    full) ARGS+=(-parallel-testing-worker-count 2) ;;
    fast|bench|rerun) ARGS+=(-parallel-testing-enabled NO) ;;
esac
[ "$MODE" != bench ] || TIMING=1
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
(cd "$TREE" && TEST_RUNNER_PAINT_TEST_ORIENTATION=$ORIENT SIMLOCK_TIMING=$TIMING tools/simlock.sh xcodebuild test-without-building \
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
check_ui_source
source "$TREE/tools/ship-evidence.sh"
ship_record "$TREE" "$XCRESULT" "$CONFIG" "simulator:$UDID:iPad-9th-generation:$ORIENT" \
    "$FINAL" "$LABEL ${ARGS[*]:0:3}" "$LOG" || exit 1
exit $FINAL
