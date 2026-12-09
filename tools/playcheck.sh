#!/bin/bash
# **The install gate: the owner's playcheck, judged on the real memory of the render server and the app.**
#
#   tools/playcheck.sh <simulator-udid> [extra xcodebuild args, e.g. -configuration Release]
#
# Erases and boots the simulator (an iPad (9th generation) one — the owner's device) once it holds the simulator
# slot, so its `backboardd` starts fresh and its peak is this run's; samples that `backboardd` and the app once a
# second from the Mac (tools/sim-footprint-sampler.sh); runs `PlaycheckGateUITests` against the
# samples (TEST_RUNNER_PLAYCHECK_FOOTPRINT_CSV), which asserts the budgets after every phase; then
# checks that exactly one test ran and passed. Exit 0 is green. No install without it (CLAUDE.md).
# Evidence goes to $PLAYCHECK_OUT (default ~/PaintWork/playcheck-<udid>), deleted by the caller.
set -u
UDID=${1:?usage: tools/playcheck.sh <simulator-udid> [xcodebuild args]}; shift
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${PLAYCHECK_OUT:-$HOME/PaintWork/playcheck-$UDID}
rm -rf "$OUT"; mkdir -p "$OUT"
cd "$ROOT"

ARGS=(-project PaintSoftware.xcodeproj -scheme PaintSoftware -destination "platform=iOS Simulator,id=$UDID"
      -derivedDataPath build/DerivedData "$@")
# SHIP_EVIDENCE=<name> (and SHIP_DIR) files the result for tools/ship-gate.sh — see tools/ship-evidence.sh.
# Built first, so the sampler's file is fresh when the test starts reading it.
# The compile holds a build slot (buildlock.sh: Release builds share one), not a simulator slot (Dec 7: Release builds
# outside the slot ran three at once and kept the Mac near 0 % idle).
tools/buildlock.sh xcodebuild build-for-testing "${ARGS[@]}" > "$OUT/build.log" 2>&1 \
    || { echo "playcheck: BUILD FAILED — $OUT/build.log"; exit 1; }

# Erased, booted and sampled inside the simulator slot, right before the test: a simulator booted before the build sat
# idle through it (and through simlock's wait for an idle Mac) and tools/sim-reaper.sh shut it down, so the sampler found
# no backboardd and the gate went red on "no footprint sample" (Dec 9, 5A04CCD4 shut down at 02:02 mid-build).
SIMLOCK_TIMING=1 TEST_RUNNER_PLAYCHECK_FOOTPRINT_CSV="$OUT/footprint.csv" tools/simlock.sh bash -c '
    udid=$1 csv=$2; shift 2
    xcrun simctl shutdown "$udid" 2>/dev/null
    xcrun simctl erase "$udid" || exit 1
    xcrun simctl boot "$udid" && xcrun simctl bootstatus "$udid" -b >/dev/null || exit 1
    tools/sim-footprint-sampler.sh "$udid" "$csv" & sampler=$!
    xcodebuild "$@"; rc=$?
    kill $sampler 2>/dev/null
    exit $rc' playcheck "$UDID" "$OUT/footprint.csv" test-without-building "${ARGS[@]}" \
    -resultBundlePath "$OUT/playcheck.xcresult" -only-testing:PaintSoftwareUITests/PlaycheckGateUITests -parallel-testing-enabled NO \
    > "$OUT/test.log" 2>&1

grep "^PLAYCHECK " "$OUT/test.log"
SUMMARY=$(xcrun xcresulttool get test-results summary --path "$OUT/playcheck.xcresult" 2>/dev/null)
TOTAL=$(echo "$SUMMARY" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("totalTestCount",0), d.get("passedTests",0))' 2>/dev/null)
CONFIG=Debug   # the scheme's test action, unless the caller passed -configuration
PREV=""; for a in "$@"; do [ "$PREV" = -configuration ] && CONFIG=$a; PREV=$a; done
# SHIP_EVIDENCE=<name>: file this run for tools/ship-gate.sh (tools/ship-evidence.sh).
. "$ROOT/tools/ship-evidence.sh"
ship_record "$ROOT" "$OUT/playcheck.xcresult" "$CONFIG" "simulator:$UDID" "$([[ "$TOTAL" == "1 1" ]] && echo 0 || echo 1)" \
    "PlaycheckGateUITests $*" "$OUT/test.log"
if [[ "$TOTAL" != "1 1" ]]; then
    grep -E "error:|failed" "$OUT/test.log" | head -20
    echo "playcheck: RED — tests run/passed: ${TOTAL:-none}; log $OUT/test.log"
    exit 1
fi
echo "playcheck: GREEN — evidence in $OUT"
