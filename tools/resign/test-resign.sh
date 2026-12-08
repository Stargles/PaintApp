#!/bin/bash
# Behavioural tests for tools/resign/resign.sh. No build, no device, no portal, no keychain:
# xcodebuild, xcrun (devicectl), security, codesign, osascript and pmset are fakes that record
# their calls; git is real, over a local fixture origin.
#   bash tools/resign/test-resign.sh [script]
set -euo pipefail
SCRIPT=${1:-$(cd "$(dirname "$0")" && pwd)/resign.sh}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/resign-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
FAKE="$WORK/fake"; BIN="$WORK/bin"; CFG="$WORK/config"; STAGE="$WORK/stage"
mkdir -p "$FAKE" "$BIN" "$CFG" "$STAGE"
UUID=E3B83820-DF74-5042-B52B-0D5BA17E4877
PASS=0

# ---- fakes
cat > "$BIN/xcodebuild" <<'EOF'
#!/bin/bash
echo "xcodebuild $*" >> "$FAKE_DIR/calls"
[[ "$1" == clean ]] && exit 0
dd=""; prev=""; for a in "$@"; do [[ "$prev" == -derivedDataPath ]] && dd=$a; prev=$a; done
cat "$FAKE_DIR/build_out" 2>/dev/null || true
rc=$(cat "$FAKE_DIR/build_rc" 2>/dev/null || echo 0)
[[ -e "$FAKE_DIR/device_ok" && "$*" == *platform=iOS,id=* ]] && rc=0
[[ "$rc" == 0 ]] || exit "$rc"
app="$dd/Build/Products/Release-iphoneos/PaintSoftware.app"
mkdir -p "$app"
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CreationDate</key><date>%s</date><key>ExpirationDate</key><date>%s</date></dict></plist>' \
  "$(cat "$FAKE_DIR/profile_created")" "$(cat "$FAKE_DIR/profile_exp")" > "$app/embedded.mobileprovision"
git -C "$(dirname "$dd")/.." rev-parse HEAD > "$app/source"
EOF
cat > "$BIN/xcrun" <<'EOF'
#!/bin/bash
echo "xcrun $*" >> "$FAKE_DIR/calls"
case "$2 $3" in
  "list devices") cat "$FAKE_DIR/devices" ;;
  "device install") exit "$(cat "$FAKE_DIR/install_rc" 2>/dev/null || echo 0)" ;;
  "device info")
    if [[ "$4" == processes ]]; then
      [[ -e "$FAKE_DIR/processes_fail" ]] && exit 1
      printf '1  /sbin/launchd\n2239  /usr/libexec/logd\n'
      [[ -e "$FAKE_DIR/app_running" ]] && echo "19502  /private/var/containers/Bundle/Application/B839087C/PaintSoftware.app/PaintSoftware      "
      echo "19600  /private/var/containers/Bundle/Application/CCCC/PaintSoftwareUITests-Runner.app/PaintSoftwareUITests-Runner"
      exit 0
    fi
    echo "PaintSoftware   Starg.PaintSoftware   1.0" ;;
  "device copy")
    [[ -e "$FAKE_DIR/marker_fail" ]] && exit 1
    dest=; while [[ $# -gt 0 ]]; do [[ "$1" == --destination ]] && dest=$2; shift; done
    cp "$FAKE_DIR/marker" "$dest" ;;
esac
EOF
cat > "$BIN/security" <<'EOF'
#!/bin/bash
echo "security $1" >> "$FAKE_DIR/calls"
[[ "$1" == set-keychain-settings ]] && echo "security $*" >> "$FAKE_DIR/keychain_settings"
case "$1" in
  find-identity) echo '1) ABC "Apple Development: Fixture"' ;;
  cms) cat "${@: -1}" ;;
esac
EOF
# Xcode's preferences: one Apple ID unless signed_out (empty list) or prefs_fail (unreadable).
cat > "$BIN/defaults" <<'EOF2'
#!/bin/bash
echo "defaults $*" >> "$FAKE_DIR/defaults_calls"
[[ -e "$FAKE_DIR/prefs_fail" ]] && exit 1
ids='<string>owner@example.invalid</string>'; [[ -e "$FAKE_DIR/signed_out" ]] && ids=''
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>DVTDeveloperAccountManagerAppleIDLists</key><dict><key>IDE.Identifiers.Prod</key><array>%s</array></dict></dict></plist>' "$ids"
EOF2
# The ship gate: green unless gate_red names the sha (or holds "all").
cat > "$BIN/ship-gate" <<'EOF'
#!/bin/bash
echo "ship-gate $*" >> "$FAKE_DIR/calls"
[[ -e "$FAKE_DIR/gate_red" ]] && grep -qxE "all|$1" "$FAKE_DIR/gate_red" && exit 1
exit 0
EOF
chmod +x "$BIN/ship-gate"
printf '#!/bin/bash\necho "codesign $*" >> "$FAKE_DIR/calls"\n' > "$BIN/codesign"
printf '#!/bin/bash\necho "osascript $*" >> "$FAKE_DIR/notify"\n' > "$BIN/osascript"
printf '#!/bin/bash\necho "pmset $*" >> "$FAKE_DIR/calls"\n' > "$BIN/pmset"
printf '#!/bin/bash\nexit 0\n' > "$BIN/caffeinate"
chmod +x "$BIN"/*

# ---- fixture repository: origin with installed -> next on main, and an unrelated branch
G() { GIT_AUTHOR_NAME=F GIT_AUTHOR_EMAIL=f@x.invalid GIT_COMMITTER_NAME=F GIT_COMMITTER_EMAIL=f@x.invalid git "$@"; }
SRC="$WORK/src"; ORIGIN="$WORK/origin.git"; CLONE="$WORK/PaintApp"
G init -q -b main "$SRC"
commit() { echo "$1" > "$SRC/$1"; G -C "$SRC" add "$1"; G -C "$SRC" commit -q -m "$1"; G -C "$SRC" rev-parse HEAD; }
OLD=$(commit old)
INSTALLED=$(commit installed)
G clone -q --bare "$SRC" "$ORIGIN"
G clone -q "$ORIGIN" "$CLONE"
NEXT=$(commit next)
G -C "$SRC" checkout -q -b other "$OLD"; UNRELATED=$(commit unrelated); G -C "$SRC" checkout -q main
G -C "$SRC" push -q "$ORIGIN" main

cat > "$CFG/.env" <<EOF
KEYCHAIN_PASSWORD=fixture
SIGNING_IDENTITY="Apple Development: Fixture"
PROJECT_DIR=$CLONE
PROJECT_FILE=PaintSoftware.xcodeproj
SCHEME=PaintSoftware
EOF

iso() { date -u -r "$(( $(date +%s) + $1 ))" '+%Y-%m-%dT%H:%M:%SZ'; }
old_build() { mkdir -p "$STAGE/device-old/PaintSoftware.app"; echo "$STAGE/device-old/PaintSoftware.app"; }

# reset <installed expiry offset> — fresh state, runtime, fakes; iPad reachable, portal mints +7 d.
reset() {
    rm -rf "$FAKE"/* "$CFG/resign_runtime" "$CFG/resign.log" "$STAGE"/*
    printf 'LAST_APP_PATH=%s\nLAST_SOURCE_SHA=%s\nLAST_PROFILE_EXPIRATION=%s\nLAST_PROFILE_CREATION=%s\n' \
        "$(old_build)" "$INSTALLED" "$(iso "$1")" "$(iso $(( $1 - 604800 )))" > "$CFG/resign_state"
    printf 'X  x  %s  available (paired)  iPad\n' "$UUID" > "$FAKE/devices"
    iso 604800 > "$FAKE/profile_exp"; iso 0 > "$FAKE/profile_created"
    : > "$FAKE/calls"
    G -C "$CLONE" remote set-url origin "$ORIGIN"
    G -C "$CLONE" checkout -q --detach "$INSTALLED"
}
run() { local rc=0
    FAKE_DIR="$FAKE" RESIGN_PATH_PREFIX="$BIN" RESIGN_CONFIG_DIR="$CFG" RESIGN_STAGE_ROOT="$STAGE" RESIGN_SHIP_GATE="$BIN/ship-gate" \
        RESIGN_RUN_USER="$(id -un)" bash "$SCRIPT" "$@" || rc=$?; [[ $rc == 0 ]] || die "script exited $rc"
}
get() { sed -n "s/^$1=//p" "$CFG/resign_state"; }
ok() { PASS=$((PASS + 1)); echo "PASS $1"; }
die() { echo "FAIL $1"; echo "--- log"; cat "$CFG/resign.log" 2>/dev/null; echo "--- calls"; cat "$FAKE/calls"; exit 1; }
valid_state() {
    [[ "$(get LAST_SOURCE_SHA)" =~ ^[0-9a-f]{40}$ && -n "$(get LAST_PROFILE_EXPIRATION)" && -d "$(get LAST_APP_PATH)" ]] \
        || die "$1: state no longer names an existing installed build"
}

# 1. Nothing due, nothing staged: no device query, no build, nothing logged.
reset 259200; run
[[ ! -s "$FAKE/calls" && ! -s "$CFG/resign.log" ]] || die "idle tick touched a tool or the log"
ok "idle tick makes no devicectl/xcodebuild call"

# 2. Expired, iPad locked away: signs for the generic destination, stages, does not install or notify.
reset -300; printf 'X  x  %s  unavailable  iPad\n' "$UUID" > "$FAKE/devices"; run
grep -q 'xcodebuild build .*-destination generic/platform=iOS' "$FAKE/calls" || die "did not build generic"
! grep -q 'platform=iOS,id=' "$FAKE/calls" || die "named the iPad while signing"
! grep -q 'device install' "$FAKE/calls" || die "installed on an unavailable iPad"
[[ ! -e "$FAKE/notify" ]] || die "notified for an unreachable iPad"
[[ ! -e "$FAKE/keychain_settings" ]] || die "changed the login keychain's lock settings: $(cat "$FAKE/keychain_settings")"
STAGED=$(get STAGED_APP_PATH)
[[ -d "$STAGED" && "$(get STAGED_SOURCE_SHA)" == "$NEXT" && "$(get LAST_SOURCE_SHA)" == "$INSTALLED" ]] || die "staging"
[[ "$(cat "$STAGED/source")" == "$NEXT" ]] || die "staged build is not of origin/main"
valid_state "unreachable"
ok "unreachable iPad at sign time: signs generic, stages, no install, no notify"

# 3. Same tick again while still away: no rebuild, one device query.
: > "$FAKE/calls"; run
! grep -q xcodebuild "$FAKE/calls" || die "rebuilt a staged build"
[[ "$(grep -c 'list devices' "$FAKE/calls")" == 1 ]] || die "device query count"
ok "pending install while away: no rebuild, only a device query"

# 3b. iPad available and PaintSoftware listed: devicectl cannot tell foreground from suspended, so the
# app's own marker decides. Foreground, a fresh away, no marker and a failed read all defer (nothing
# installed, state untouched, quiet); away for longer than AWAY_SETTLE installs (case 4). A failed
# process query defers.
printf 'X  x  %s  available (paired)  iPad\n' "$UUID" > "$FAKE/devices"
stamp() { date -u -v-"$1"S '+{"mark":"'"$2"'","at":"%Y-%m-%dT%H:%M:%SZ"}' > "$FAKE/marker"; }
defers() {   # $1 = what the case is
  : > "$FAKE/calls"; run
  ! grep -q 'device install' "$FAKE/calls" || die "installed: $1"
  [[ -n "$(get STAGED_APP_PATH)" && "$(get LAST_SOURCE_SHA)" == "$INSTALLED" && ! -e "$FAKE/notify" ]] || die "state: $1"
  grep -q 'PaintSoftware is in use' "$CFG/resign.log" || die "no reason logged: $1"
}
touch "$FAKE/app_running"
stamp 3600 foreground; defers "foreground app"
stamp 10 away;         defers "app left seconds ago"
rm -f "$FAKE/marker";  defers "no marker"
stamp 3600 away; touch "$FAKE/marker_fail"; defers "marker unreadable"
rm -f "$FAKE/marker_fail"
rm -f "$FAKE/app_running"; touch "$FAKE/processes_fail"; : > "$FAKE/calls"; run
! grep -q 'device install' "$FAKE/calls" || die "installed with an unreadable process list"
[[ -n "$(get STAGED_APP_PATH)" && ! -e "$FAKE/notify" ]] || die "query-failure state"
rm -f "$FAKE/processes_fail"
ok "foreground / fresh-away / no marker / failed reads: no install, state kept, quiet"

# 4. The app is still listed but has been suspended for an hour (marker away): installs the staged
# build, promotes it, deletes the superseded one.
touch "$FAKE/app_running"; stamp 3600 away; : > "$FAKE/calls"; run
rm -f "$FAKE/app_running"
grep -q "device install app --device $UUID $STAGED" "$FAKE/calls" || die "no install"
[[ "$(get LAST_APP_PATH)" == "$STAGED" && "$(get LAST_SOURCE_SHA)" == "$NEXT" && -z "$(get STAGED_APP_PATH)" ]] || die "promotion"
[[ ! -e "$STAGE/device-old" ]] || die "superseded build kept"
valid_state "promote"
ok "listed but suspended for an hour: installs, promotes staged to installed, deletes superseded build"

# 5. Fetch fails: rebuilds the installed source, no notification.
reset -300; G -C "$CLONE" remote set-url origin "$WORK/no-such-origin"; run
grep -q 'device install' "$FAKE/calls" || die "fetch-fail build not installed"
[[ "$(get LAST_SOURCE_SHA)" == "$INSTALLED" && "$(cat "$(get LAST_APP_PATH)/source")" == "$INSTALLED" ]] || die "fetch-fail source"
[[ ! -e "$FAKE/notify" ]] || die "notified for a fetch failure"
valid_state "fetch"
ok "fetch fails: builds and installs the installed source"

# 6. origin/main unrelated to the installed source: refuses to build and notifies.
reset -300; G -C "$SRC" push -q -f "$ORIGIN" "$UNRELATED:main"; run
! grep -q 'xcodebuild build' "$FAKE/calls" || die "built unrelated history"
[[ -e "$FAKE/notify" && -z "$(get STAGED_APP_PATH)" ]] || die "unrelated history not reported"
valid_state "unrelated"
G -C "$SRC" push -q -f "$ORIGIN" "$NEXT:main"
ok "unrelated origin/main: fails closed and notifies"

# 7. Inside the last hour the portal returns the same profile: quiet, then no rebuild until expiry.
reset 1800; get LAST_PROFILE_EXPIRATION > "$FAKE/profile_exp"; run
[[ -z "$(get STAGED_APP_PATH)" && ! -e "$FAKE/notify" ]] || die "same profile before expiry staged or notified"
grep -q 'VERDICT: WAIT — the build reused the current profile' "$CFG/resign.log" || die "same-profile verdict"
: > "$FAKE/calls"; run
[[ ! -s "$FAKE/calls" ]] || die "rebuilt before expiry after a same-profile answer"
ok "same profile before expiry: quiet skip, no rebuild until expiry"

# 8. After expiry the portal still returns the dead profile: fail and notify.
reset -600; get LAST_PROFILE_EXPIRATION > "$FAKE/profile_exp"; run
[[ -e "$FAKE/notify" && -z "$(get STAGED_APP_PATH)" ]] || die "stale profile after expiry not reported"
grep -q 'VERDICT: FAIL — the build reused an expired profile' "$CFG/resign.log" || die "stale verdict"
valid_state "stale"
ok "same profile after expiry: FAIL and notify"

# 9. No Apple ID session: notifies; a second failure within the backoff does not rebuild.
reset -600; echo 'error: No Accounts' > "$FAKE/build_out"; echo 65 > "$FAKE/build_rc"; run
grep -q 'no Apple ID session' "$FAKE/notify" || die "No Accounts not notified"
: > "$FAKE/calls"; run
! grep -q xcodebuild "$FAKE/calls" || die "rebuilt inside the failure backoff"
ok "No Accounts: notifies once, backs off"

# 10. Portal has no device: falls back to naming the iPad.
reset -600; echo 'error: Your team has no devices from which to generate a provisioning profile' > "$FAKE/build_out"
echo 65 > "$FAKE/build_rc"
touch "$FAKE/device_ok"; run
grep -q "xcodebuild build .*platform=iOS,id=$UUID.*-allowProvisioningDeviceRegistration" "$FAKE/calls" || die "no device fallback"
[[ "$(get LAST_SOURCE_SHA)" == "$NEXT" ]] || die "device fallback did not produce an installed build"
ok "portal has no device: retries with the iPad named"

# 11. Install fails on a reachable iPad: staged kept, state still the old build, no notification.
reset -300; echo 1 > "$FAKE/install_rc"; run
[[ -n "$(get STAGED_APP_PATH)" && "$(get LAST_SOURCE_SHA)" == "$INSTALLED" && ! -e "$FAKE/notify" ]] || die "install failure handling"
valid_state "install-fail"
ok "install failure: keeps staged and installed records, retries quietly"

# 12. A staged build whose profile has died is dropped and signing runs again.
rm -f "$FAKE/install_rc"
sed -i '' "s/^STAGED_PROFILE_EXPIRATION=.*/STAGED_PROFILE_EXPIRATION=$(iso -60)/" "$CFG/resign_state"
DEAD=$(get STAGED_APP_PATH); rm -f "$CFG/resign_runtime"; : > "$FAKE/calls"; run
[[ ! -e "$DEAD" || "$(get LAST_APP_PATH)" == "$DEAD" ]] || die "dead staged build kept"
grep -q 'xcodebuild build' "$FAKE/calls" || die "did not re-sign after dropping a dead staged build"
valid_state "dead-staged"
ok "expired staged build: dropped, re-signed"

# 13. Lock contention: a second tick exits at once and touches nothing.
reset -300
lockf -k "$CFG/resign.lock" sleep 60 & HOLDER=$!
sleep 0.5; run
[[ ! -s "$FAKE/calls" && -z "$(get STAGED_APP_PATH)" ]] || die "ran while the lock was held"
pkill -9 -P "$HOLDER" 2>/dev/null || true; kill -9 "$HOLDER" 2>/dev/null || true; wait "$HOLDER" 2>/dev/null || true
run
[[ "$(get LAST_SOURCE_SHA)" == "$NEXT" ]] || die "a killed holder wedged the lock"
ok "lock contention: second tick exits; a dead holder does not wedge it"

# 14. Dry run plans wakes around expiry and touches nothing.
reset 7200; out=$(run --dry-run)
[[ ! -s "$FAKE/calls" ]] || die "dry run called a tool"
[[ "$(grep -c 'would wake at' <<< "$out")" == 3 ]] || die "dry run wake plan: $out"
ok "dry run: three wakes planned, no tool called"

# 15. Xcode signed out with days of profile left: the idle tick says so at once (no build, no portal),
# once an hour in the log and once per notify interval to the owner.
reset 259200; touch "$FAKE/signed_out"; run
grep -q 'VERDICT: FAIL — Xcode is signed out' "$CFG/resign.log" || die "signed-out Xcode not logged days ahead"
grep -q 'Xcode is signed out' "$FAKE/notify" 2>/dev/null || die "signed-out Xcode not notified days ahead"
! grep -q xcodebuild "$FAKE/calls" || die "built to discover a signed-out Xcode"
run
[[ "$(grep -c 'Xcode is signed out' "$CFG/resign.log")" == 1 ]] || die "signed-out line repeated within the hour"
[[ "$(grep -c osascript "$FAKE/notify")" == 1 ]] || die "signed-out notification not rate-limited"
ok "signed out days before expiry: logged and notified on the idle tick, no build"

# 16. Signed out at expiry: no pointless builds; signing back in signs on the next tick, backoff or not.
reset -600; touch "$FAKE/signed_out"; run; run
! grep -q xcodebuild "$FAKE/calls" || die "built while Xcode was signed out"
sed -i '' '/^NEXT_SIGN_AFTER=/d' "$CFG/resign_runtime"; echo "NEXT_SIGN_AFTER=$(( $(date +%s) + 900 ))" >> "$CFG/resign_runtime"
rm -f "$FAKE/signed_out"; run
grep -q 'Xcode has an Apple ID again' "$CFG/resign.log" || die "return of the Apple ID not logged"
grep -q 'xcodebuild build' "$FAKE/calls" || die "did not sign as soon as the Apple ID came back"
[[ "$(get LAST_SOURCE_SHA)" == "$NEXT" ]] || die "sign after sign-in did not install"
valid_state "signed back in"
ok "signed out at expiry: no builds; signing in signs and installs on the next tick"

# 17. Preferences unreadable: not reported as signed out; the idle tick stays silent.
reset 259200; touch "$FAKE/prefs_fail"; run
[[ ! -s "$FAKE/calls" && ! -s "$CFG/resign.log" && ! -e "$FAKE/notify" ]] || die "unreadable prefs treated as signed out"
ok "unreadable Xcode preferences: no false alarm"

# 18. origin/main without a green ship gate: the installed source is renewed, never the new code.
reset -300; echo all > "$FAKE/gate_red"; run
[[ "$(get LAST_SOURCE_SHA)" == "$INSTALLED" ]] || die "a red gate let new code be installed ($(get LAST_SOURCE_SHA))"
[[ -z "$(get STAGED_SOURCE_SHA)" || "$(get STAGED_SOURCE_SHA)" == "$INSTALLED" ]] || die "a red gate let new code be staged"
grep -q 'has no green ship gate' "$CFG/resign.log" || die "the red gate was not logged"
grep -q 'device install' "$FAKE/calls" || die "the renewed installed source was not installed"
valid_state "red gate"
ok "red ship gate at sign time: renews and installs the installed source"

# 19. A staged new build whose gate is red by install time: dropped, never installed.
reset -300; printf 'X  x  %s  unavailable  iPad\n' "$UUID" > "$FAKE/devices"; run
[[ "$(get STAGED_SOURCE_SHA)" == "$NEXT" ]] || die "PREMISE: the new code staged while the gate was green"
printf 'X  x  %s  available (paired)  iPad\n' "$UUID" > "$FAKE/devices"; echo "$NEXT" > "$FAKE/gate_red"; : > "$FAKE/calls"; run
! grep -q 'device install' "$FAKE/calls" || die "installed new code whose gate is red"
[[ -z "$(get STAGED_SOURCE_SHA)" && "$(get LAST_SOURCE_SHA)" == "$INSTALLED" ]] || die "the refused build was kept staged or promoted"
valid_state "gate red at install"
ok "gate red at install time: the staged new build is dropped, not installed"

echo "All $PASS passed."
