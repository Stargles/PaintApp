#!/bin/bash
# Run the PaintSoftwareUITests bundle on the owner's iPad — a third test slot beside simlock's two simulator slots.
#
#   tools/ipad-test.sh                                  # the fast tier (docs/TESTING.md), Release
#   tools/ipad-test.sh -only-testing:PaintSoftwareUITests/FooLogicTests [-only-testing:…]
#   CONFIG=Debug tools/ipad-test.sh …
#
# Any argument is passed to `xcodebuild test-without-building` (selectors, -skip-testing, -test-iterations …). With no
# -only-testing the fast tier runs: the LogicTests, CharacterizationTests and PerfBaselineTests classes, from file names.
# Prints the xcresult counts (and, for the fast tier or whole-class selectors, the static `func test` count to reconcile them against) and the
# failing tests. Result bundle and log: build/ipad-test/ in this tree, replaced on every run.
#
# **The owner's app is never touched.** The app under test is built as APP_ID (Starg.PaintSoftware.tests) through
# the project-level APP_BUNDLE_IDENTIFIER setting, which only the app target reads — a command-line
# PRODUCT_BUNDLE_IDENTIFIER would rename the test runner too. So the test app has its own container: no test can reach
# the owner's gallery, settings, brushes or palettes. The built app and the .xctestrun are checked to name APP_ID and
# never Starg.PaintSoftware before anything is installed; the owner's app (version and build) is read before and
# after, and a change is reported loudly (exit 3). At exit the test app and the runner are uninstalled — so the iPad
# never shows a second "PaintSoftware" icon the owner could draw in — and `uninstall_ours` refuses any other id.
#
# UI classes (*UITests) are refused unless IPADTEST_ALLOW_UI=1: some write to the iPad's Photos library, which every
# app shares (export, the BrushMenu photo tip), and the owner's camera roll is his. Those tests, listed in
# tools/ship-skips.txt, are skipped here on every run whatever the selectors (orchestrator ruling, Dec 9).
# UI classes run (Dec 7, BuildLabelUITests): their app is launched through the iPad's launcher, not Xcode's — see below.
#
# The iPad must be awake and unlocked: a locked or unavailable iPad exits 2 at once with a message, never a retry.
# The compile holds a tools/buildlock.sh slot (released before the device run, which holds only the iPad lock).
# Holds /tmp/paintapp-ipadlock (one run on the iPad at a time; a dead owner's lock is reclaimed). IPADLOCK_TIMEOUT
# (seconds, default 0 = wait forever) bounds the wait; on timeout it exits 75.
# SHIP_EVIDENCE=<name> (and SHIP_DIR) files the result for tools/ship-gate.sh — see tools/ship-evidence.sh.
# Exit: 0 green, 1 build or test failure, 2 iPad unavailable or locked, 3 owner's app changed, 64 usage, 75 lock wait.
# Needs the Bash sandbox off. bash 3.2.
set -u -o pipefail

TREE=$(cd "$(dirname "$0")/.." && pwd)
DEV=E3B83820-DF74-5042-B52B-0D5BA17E4877
OWNER_ID=Starg.PaintSoftware
APP_ID=Starg.PaintSoftware.tests
RUNNER_ID=Starg.PaintSoftwareUITests.xctrunner
CONFIG=${CONFIG:-Release}
OUT=$TREE/build/ipad-test
DD=$TREE/build/DerivedData-ipad
LOCK=/tmp/paintapp-ipadlock
LOCK_TIMEOUT=${IPADLOCK_TIMEOUT:-0}

say() { echo "ipad-test: $*" >&2; }

for a in "$@"; do
    case $a in
        *BUNDLE_IDENTIFIER=*|-destination|-derivedDataPath|-resultBundlePath|-xctestrun|-configuration)
            say "refusing $a: the script owns the bundle id, destination, paths and configuration (CONFIG=Debug|Release)"
            exit 64 ;;
        -only-testing*/*UITests|-only-testing*/*UITests/*)
            if [ "${IPADTEST_ALLOW_UI:-0}" != 1 ]; then
                say "refusing $a: a UI class may write to the iPad's shared Photos library; set IPADTEST_ALLOW_UI=1 if it does not"
                exit 64
            fi ;;
    esac
done
case $CONFIG in Debug|Release) ;; *) say "CONFIG must be Debug or Release"; exit 64 ;; esac

# ---------------------------------------------------------------- selectors
ARGS=("$@")
FAST_TIER=1
for a in "$@"; do case $a in -only-testing*) FAST_TIER=0 ;; esac; done
STATIC=""
if [ "$FAST_TIER" = 1 ]; then
    FILES=$(ls "$TREE"/PaintSoftwareUITests/*.swift | grep -E "LogicTests\.swift$|CharacterizationTests\.swift$|/PerfBaselineTests\.swift$")
    for f in $FILES; do ARGS+=("-only-testing:PaintSoftwareUITests/$(basename "$f" .swift)"); done
    STATIC=$(cat $FILES | grep -cE "^[[:space:]]*(@[A-Za-z]+[[:space:]]+)*(override[[:space:]]+)?func[[:space:]]+test[A-Za-z0-9_]*\(\)")
else   # whole-class selectors only (one class per file, named after it): count their tests too
    FILES=""
    for a in "$@"; do case $a in
        -only-testing:PaintSoftwareUITests/*/*) FILES=""; break ;;
        -only-testing:PaintSoftwareUITests/*) f=$TREE/PaintSoftwareUITests/${a##*/}.swift
            [ -f "$f" ] || { say "no file for ${a##*/} — resolve the class (docs/TESTING.md)"; exit 64; }
            FILES="$FILES $f" ;;
    esac; done
    [ -n "$FILES" ] && STATIC=$(cat $FILES | grep -cE "^[[:space:]]*(@[A-Za-z]+[[:space:]]+)*(override[[:space:]]+)?func[[:space:]]+test[A-Za-z0-9_]*\(\)")
fi

# The tests that touch the owner's Photos never run on his iPad (tools/ship-skips.txt); a static count leaves them out.
for s in $(grep -vE '^[[:space:]]*(#|$)' "$TREE/tools/ship-skips.txt" | awk '{print $1}'); do
    ARGS+=("-skip-testing:PaintSoftwareUITests/$s")
    if [ -n "$STATIC" ] && [ -n "$FILES" ] && cat $FILES | grep -qE "func[[:space:]]+${s#*/}\("; then STATIC=$((STATIC - 1)); fi
done

HELD=0
INSTALLED=0
uninstall_ours() {   # <bundle id> — only the test app and the runner, never the owner's app
    case $1 in "$APP_ID"|"$RUNNER_ID") ;; *) say "REFUSING to uninstall $1"; return 1 ;; esac
    [ "$1" != "$OWNER_ID" ] || { say "REFUSING to uninstall $1"; return 1; }
    xcrun devicectl device uninstall app --device "$DEV" "$1" >> "$OUT/devicectl.log" 2>&1
}
cleanup() {
    if [ "$INSTALLED" = 1 ]; then
        uninstall_ours "$APP_ID" && say "uninstalled $APP_ID"
        uninstall_ours "$RUNNER_ID" && say "uninstalled $RUNNER_ID"
    fi
    [ "$HELD" = 1 ] && rm -rf "$LOCK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
caffeinate -i -w $$ >/dev/null 2>&1 &

rm -rf "$OUT"; mkdir -p "$OUT"
LOG=$OUT/xcodebuild.log
XCRESULT=$OUT/result.xcresult

# ---------------------------------------------------------------- the iPad: available, unlocked
device_state() { xcrun devicectl list devices 2>/dev/null | grep "$DEV"; }
# A locked, asleep or unreachable iPad WAITS for the owner (Dec 10: the ship's sweep exited 2 four times on a locked
# iPad at 23:19 and nobody was told). The owner is told once per wait through the alert log (TOUCHID wakes the
# orchestrator, which pushes it to him); the run retries every 60 s for up to IPAD_AUTH_WAIT s (12 h), then exits 2.
ipad_ready() {
    device_state | grep -v unavailable | grep -qE "available \(paired\)|connected" || return 1
    local j=$OUT/lockstate.json
    xcrun devicectl device info lockState --device "$DEV" --json-output "$j" >/dev/null 2>&1 || return 1
    [ "$(plutil -extract result.passcodeRequired raw "$j" -o - 2>/dev/null)" = false ]
}
wait_for_ipad() {
    local start=$SECONDS told=
    until ipad_ready; do
        if [ -z "$told" ]; then
            say "the iPad is locked, asleep or unreachable — waiting for the owner to unlock it (retry every 60 s)"
            echo "$(date '+%F %T') TOUCHID Please unlock the iPad and keep it awake when you can — ${IPAD_STEP:-an iPad test run} is waiting for it (no rush; it retries for hours)." >> /tmp/paintapp-alerts.log
            told=1
        fi
        [ $((SECONDS - start)) -lt "${IPAD_AUTH_WAIT:-43200}" ] || { say "the iPad stayed locked for ${IPAD_AUTH_WAIT:-43200}s"; exit 2; }
        sleep 60
    done
}
take_ipad_lock() {   # held from here to exit: the device run only, never the compile
    local waited=0 pid
    while :; do
        if mkdir "$LOCK" 2>/dev/null; then echo $$ > "$LOCK/pid"; date +%s > "$LOCK/since"; HELD=1; return 0; fi
        pid=$(cat "$LOCK/pid" 2>/dev/null)
        if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then say "reclaiming the iPad lock from dead pid $pid"; rm -rf "$LOCK"; continue; fi
        if [ "$LOCK_TIMEOUT" -gt 0 ] && [ "$waited" -ge "$LOCK_TIMEOUT" ]; then say "the iPad is busy (pid ${pid:-?}) after ${waited}s"; exit 75; fi
        [ $((waited % 60)) -eq 0 ] && say "the iPad is in use by pid ${pid:-?}, waiting…"
        sleep 1; waited=$((waited + 1))
    done
}

owner_app() {   # the owner's app line from the iPad's app list, or "MISSING"
    local line
    line=$(xcrun devicectl device info apps --device "$DEV" 2>/dev/null | awk -v id="$OWNER_ID" 'index($0 " ", " " id " ") { print }')
    echo "${line:-MISSING}" | tr -s ' '
}

# ---------------------------------------------------------------- build (signed for the iPad, as APP_ID)
source ~/.config/paintapp/.env
security unlock-keychain -p "$KEYCHAIN_PASSWORD" ~/Library/Keychains/login.keychain-db || { say "keychain"; exit 1; }
# Products are not wiped: the intermediates would still count Info.plist as processed and the Stamp Build phase
# would find no plist (Dec 7). The bundle ids are checked after the build instead.
say "building $CONFIG for iOS as $APP_ID at $(git -C "$TREE" rev-parse --short=8 HEAD) — log $LOG"
START=$SECONDS
(cd "$TREE" && tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration "$CONFIG" \
    -destination generic/platform=iOS -derivedDataPath "$DD" -allowProvisioningUpdates \
    APP_BUNDLE_IDENTIFIER="$APP_ID") > "$LOG" 2>&1 \
    || { tail -30 "$LOG" >&2; say "build failed — $LOG"; exit 1; }
BUILD_S=$((SECONDS - START))

PRODUCTS=$DD/Build/Products
APP=$PRODUCTS/$CONFIG-iphoneos/PaintSoftware.app
RUNNER=$PRODUCTS/$CONFIG-iphoneos/PaintSoftwareUITests-Runner.app
XCTESTRUN=$(ls -t "$PRODUCTS"/*.xctestrun 2>/dev/null | head -1)
[ -n "$XCTESTRUN" ] || { say "no .xctestrun in $PRODUCTS"; exit 1; }
[ "$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist" -o -)" = "$APP_ID" ] \
    || { say "REFUSE: the built app is not $APP_ID"; exit 1; }
[ "$(plutil -extract CFBundleIdentifier raw "$RUNNER/Info.plist" -o -)" = "$RUNNER_ID" ] \
    || { say "REFUSE: the built runner is not $RUNNER_ID"; exit 1; }
# Nothing the run installs or launches may name the owner's app: walk every string in the .xctestrun.
python3 - "$XCTESTRUN" "$OWNER_ID" <<'EOF' || { say "REFUSE: $XCTESTRUN names $OWNER_ID"; exit 1; }
import plistlib, sys
def strings(v):
    if isinstance(v, dict): v = list(v.values())
    if isinstance(v, list):
        for x in v: yield from strings(x)
    elif isinstance(v, str): yield v
bad = [s for s in strings(plistlib.load(open(sys.argv[1], 'rb'))) if s == sys.argv[2] or s.endswith('/' + sys.argv[2])]
sys.exit(1 if bad else 0)
EOF

# ---------------------------------------------------------------- test (holding the iPad lock)
take_ipad_lock
wait_for_ipad
OWNER_BEFORE=$(owner_app)
say "owner's app before: $OWNER_BEFORE"
[ "$OWNER_BEFORE" != MISSING ] || { say "the owner's app $OWNER_ID is not installed — not running"; exit 3; }
say "running on the iPad ($CONFIG, built in ${BUILD_S}s) — result $XCRESULT"
INSTALLED=1
# A UI test's app is launched by the iPad's own launcher, not by Xcode (RunnerInFront.swift has the measurement: Xcode's
# launch fails on this iPad with CoreDeviceError 10004). Xcode installs the app only when it launches it, so install it
# here (the first install after a while can fail with NWError 54: once more).
for try in 1 2; do
    xcrun devicectl device install app --device "$DEV" "$APP" >> "$OUT/devicectl.log" 2>&1 && break
    [ "$try" = 2 ] && { say "could not install $APP_ID — $OUT/devicectl.log"; exit 1; }
done
START=$SECONDS
# iOS asks for the owner's Touch ID to enable UI automation about once a day, and Xcode gives up on it within a minute.
# The owner cannot act on cue (Dec 9: "you can never expect me to do an action at a certain time"), so a run that times
# out there WAITS for him: it keeps the iPad and retries every IPAD_AUTH_RETRY s (each try shows the prompt again) for
# up to IPAD_AUTH_WAIT s (default 12 h). pm-watch tells him once per lapse, not once per run.
AUTH_WAIT=${IPAD_AUTH_WAIT:-43200}; AUTH_RETRY=${IPAD_AUTH_RETRY:-120}; AUTH_START=$SECONDS
while :; do
    MARK=$(wc -l < "$LOG" 2>/dev/null || echo 0)
    TEST_RUNNER_PAINT_PLATFORM_LAUNCH=1 xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "platform=iOS,id=$DEV" \
        -resultBundlePath "$XCRESULT" -parallel-testing-enabled NO ${ARGS[@]+"${ARGS[@]}"} >> "$LOG" 2>&1
    RC=$?
    tail -n +"$((MARK + 1))" "$LOG" | grep -q "Timed out while enabling automation mode" || break
    [ $((SECONDS - AUTH_START)) -ge "$AUTH_WAIT" ] && break
    say "UI automation is waiting for the owner's Touch ID on the iPad — retrying in ${AUTH_RETRY}s (waited $(( (SECONDS - AUTH_START) / 60 )) min)"
    rm -rf "$XCRESULT"; sleep "$AUTH_RETRY"
    wait_for_ipad
done
TEST_S=$((SECONDS - START))

# ---------------------------------------------------------------- report
OWNER_AFTER=$(owner_app)
if tail -n +"$((MARK + 1))" "$LOG" | grep -qiE "Timed out while enabling automation mode|device is locked|is passcode protected|Unlock .* to Continue"; then
    say "the iPad did not enable UI automation (see $LOG): its Touch ID prompt went unanswered or the screen locked — the owner is told by pm-watch's TOUCHID alert; the run waited IPAD_AUTH_WAIT s for it"
    RC_LOCK=1
fi
if [ -d "$XCRESULT" ]; then
    xcrun xcresulttool get test-results summary --path "$XCRESULT" > "$OUT/summary.json" 2>/dev/null
    python3 - "$OUT/summary.json" "$STATIC" <<'EOF'
import json, sys
s = json.load(open(sys.argv[1]))
keys = ['result', 'totalTestCount', 'passedTests', 'failedTests', 'skippedTests', 'expectedFailures']
print('xcresult: ' + '  '.join(f'{k}={s.get(k)}' for k in keys))
if sys.argv[2]:
    n = int(sys.argv[2]); t = s.get('totalTestCount')
    print(f'static func test count: {n} — {"matches" if t == n else "DOES NOT MATCH"} the xcresult')
for f in s.get('testFailures', []):
    text = (f.get('failureText') or '').strip().splitlines()
    print(f"FAILED {f.get('testIdentifierString')}: {text[0][:200] if text else ''}")
EOF
else
    say "no result bundle — tail of $LOG:"; tail -30 "$LOG" >&2
fi
echo "wall: build ${BUILD_S}s, test ${TEST_S}s; xcodebuild exit $RC"
echo "owner's app before: $OWNER_BEFORE"
echo "owner's app after:  $OWNER_AFTER"
FINAL=0
[ "$RC" = 0 ] || FINAL=1
[ "${RC_LOCK:-0}" = 1 ] && FINAL=2
[ "$OWNER_AFTER" != "$OWNER_BEFORE" ] && FINAL=3
# SHIP_EVIDENCE=<name>: file this run for tools/ship-gate.sh (tools/ship-evidence.sh).
. "$TREE/tools/ship-evidence.sh"
ship_record "$TREE" "$XCRESULT" "$CONFIG" "ipad:$DEV" "$FINAL" "${ARGS[*]:-}" "$LOG"
if [ "$FINAL" = 3 ]; then say "!!! THE OWNER'S APP CHANGED — report this at once"; fi
exit $FINAL
