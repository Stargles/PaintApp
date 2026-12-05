#!/bin/bash
# A/B of two builds on the owner's iPad: the same PlaybackProbe scene (5000² × 5 layers × 6 frames) run in each
# mode, base and branch interleaved, ROUNDS pairs; summarize.py turns the probe JSONs into the axis table.
#
#   tools/ab-ipad/ab-ipad.sh <branch-worktree> <base-worktree>
#
# Environment (defaults): STAGE=all|build|run  OUT=~/PaintWork/ab-ipad-run  ROUNDS=2
#   MODES="playback scrub edit fill effect"  PATCH_BASE=<here>/base-probe.patch  PATCH_BRANCH=<here>/branch-probe.patch
#   DD=<OUT>/dd (STAGE=run finds the apps at $DD/ipad-<base|branch>/Build/Products/Release-iphoneos)
#
# The patches add scratch probe fields (notices, refusals by site and asker, memo holders, kernel peak, thermal
# and battery state) and are applied for the build only, then reverted. They are cut against the commits of
# TODO (18)'s A/B (base 5e5bf15a, branch tmp/dec4-s18fix) and will need refreshing as the code moves: they
# are a starting point, not a contract. Around a run, `inventory.sh before|after` reads the owner's gallery
# index (read-only `-exportProject`); the two must match.
#
# **The owner's app is never touched.** Both A/B builds are signed under a fixture bundle id (FIX below), so they
# install as a separate app with its own container, defaults and (empty) gallery: no autosave, backup snapshot or
# setting of the A/B can reach the owner's library, settings, brushes or palettes. Each run uninstalls and
# reinstalls the FIXTURE app (a fresh container, as ab.sh's simulator runs have), and the fixture app is uninstalled
# at exit. `uninstall_fixture` refuses any other bundle id. The first-ink XCUITest axis is not run here: its
# `launchOwnersScene` launches with -resetGallery and it needs a test runner and an unlocked iPad.
#
# Differences from ab.sh: device Release builds (generic/platform=iOS, -allowProvisioningUpdates, codesign and
# profile expiry checked); no -uiTestTextureBudgetBytes (the iPad's own budget); no simulator footprint sampler (its
# rows read "not recorded"); no idle band (the Mac's load does not time the iPad); probe JSON pulled with
# `devicectl device copy from`. ab-ipad-<tree>.patch = ab-<tree>.patch plus thermal/battery state in the `ab` block.
# Needs the Bash sandbox off. bash 3.2.
set -u -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 2 ] || { echo "usage: ab-ipad.sh <branch-worktree> <base-worktree>" >&2; exit 64; }
BRANCH_TREE=$(cd "$1" && pwd) || exit 64
BASE_TREE=$(cd "$2" && pwd) || exit 64

DEV=E3B83820-DF74-5042-B52B-0D5BA17E4877
FIX=Starg.PaintSoftware.ab18          # the fixture app; never the owner's Starg.PaintSoftware
STAGE=${STAGE:-all}
OUT=${OUT:-$HOME/PaintWork/ab-ipad-run}
DD=${DD:-$OUT/dd}
PATCH_BASE=${PATCH_BASE:-$HERE/base-probe.patch}
PATCH_BRANCH=${PATCH_BRANCH:-$HERE/branch-probe.patch}
ROUNDS=${ROUNDS:-2}
MODES=${MODES-"playback scrub edit fill effect"}   # set but empty runs no mode (not the default)
patch_of() { [ "$1" = base ] && echo "$PATCH_BASE" || echo "$PATCH_BRANCH"; }
patched_files() { sed -n "s|^+++ b/||p" "$(patch_of "$1")"; }
mkdir -p "$OUT" "$DD"
RUNS=$OUT/runs.txt
touch "$RUNS"

log() { echo "$(date '+%H:%M:%S') $*" | tee -a "$OUT/driver.log"; }
die() { log "ABORT: $*"; exit "${DIE_CODE:-1}"; }
tree_of() { [ "$1" = base ] && echo "$BASE_TREE" || echo "$BRANCH_TREE"; }
app_of() { echo "$DD/ipad-$1/Build/Products/Release-iphoneos/PaintSoftware.app"; }

APPLIED=""
INSTALLED_FIXTURE=0

revert() {   # <tree name>
    local tree; tree=$(tree_of "$1")
    git -C "$tree" apply -R "$(patch_of "$1")" || { log "REVERT FAILED in $tree — run: git -C $tree apply -R $(patch_of $1)"; return 1; }
    APPLIED=${APPLIED/ $1/}
    log "patch reverted in $tree"
}

uninstall_fixture() {
    [ "$FIX" = Starg.PaintSoftware.ab18 ] || { log "REFUSING to uninstall $FIX"; return 1; }
    xcrun devicectl device uninstall app --device "$DEV" "$FIX" >> "$OUT/devicectl.log" 2>&1
}

cleanup() {
    local t
    for t in $APPLIED; do revert "$t"; done
    if [ "$INSTALLED_FIXTURE" = 1 ]; then uninstall_fixture && log "fixture app $FIX uninstalled"; fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# "available (paired)" or "connected" (tunnel up) are usable; "unavailable" is asleep, locked or off the network.
device_available() { xcrun devicectl list devices 2>/dev/null | grep "$DEV" | grep -v unavailable | grep -qE "available \(paired\)|connected"; }

verify_app() {   # <app> <expected bundle id>
    local app=$1 bid exp exp_epoch
    codesign --verify --deep --strict "$app" || { log "codesign failed: $app"; return 1; }
    bid=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist" -o -)
    [ "$bid" = "$2" ] || { log "bundle id $bid, wanted $2"; return 1; }
    exp=$(security cms -D -i "$app/embedded.mobileprovision" | plutil -extract ExpirationDate raw - -o -) || return 1
    exp_epoch=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$exp" +%s) || return 1
    [ $((exp_epoch - $(date +%s))) -ge 3600 ] || { log "REFUSE: profile expires $exp"; return 1; }
    log "verified $app: $bid, profile expires $exp"
}

# ---------------------------------------------------------------- preflight
log "stage=$STAGE out=$OUT branch=$BRANCH_TREE base=$BASE_TREE fixture=$FIX"
free_gib=$(df -g "$HERE" | awk 'NR==2 { print $4 }')
[ "$free_gib" -ge 5 ] || die "only ${free_gib} GiB free"
caffeinate -i -w $$ >/dev/null 2>&1 &

# ---------------------------------------------------------------- build (both trees at once, branch 120 s behind)
build() {   # <tree name>
    local t=$1 tree rc start; tree=$(tree_of "$1")
    rm -rf "$DD/ipad-$t/Build/Products"
    log "building $t (Release, generic/platform=iOS, $FIX) at $(git -C "$tree" rev-parse --short=8 HEAD)"
    start=$SECONDS
    (cd "$tree" && xcodebuild build -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Release \
        -destination generic/platform=iOS -derivedDataPath "$DD/ipad-$t" -allowProvisioningUpdates \
        PRODUCT_BUNDLE_IDENTIFIER=$FIX) > "$OUT/build-$t.log" 2>&1
    rc=$?
    log "$t xcodebuild exit $rc in $((SECONDS - start))s"
    return $rc
}
if [ "$STAGE" != run ]; then
    [ -s "$RUNS" ] && die "$OUT already holds runs: resume with STAGE=run, or take a new OUT"
    source ~/.config/paintapp/.env
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" ~/Library/Keychains/login.keychain-db || die "keychain"
    for t in base branch; do
        tree=$(tree_of $t)
        git -C "$tree" diff --quiet HEAD -- $(patched_files $t) || die "$tree has uncommitted changes in a file the patch touches"
        git -C "$tree" apply "$(patch_of $t)" || die "applying $(patch_of $t)"
        APPLIED="$APPLIED $t"
    done
    build base & PB=$!
    sleep 120
    build branch & PR=$!
    wait $PB; rb=$?; wait $PR; rr=$?
    revert base; revert branch
    [ $rb = 0 ] || die "base build failed — $OUT/build-base.log"
    [ $rr = 0 ] || die "branch build failed — $OUT/build-branch.log"
    for t in base branch; do
        verify_app "$(app_of $t)" "$FIX" || die "$t app failed verification"
        echo "$t sha=$(git -C "$(tree_of $t)" rev-parse HEAD) patch=$(shasum "$(patch_of $t)" | cut -c1-12) bundle=$FIX" >> "$OUT/meta.txt"
    done
fi
if [ "$STAGE" = build ]; then log "build stage done"; exit 0; fi
for t in base branch; do [ -d "$(app_of $t)" ] || die "no $t app — run STAGE=build first"; verify_app "$(app_of $t)" "$FIX" || die "$t app"; done

# ---------------------------------------------------------------- probe runs
DIE_CODE=2
device_available || die "iPad $DEV is not available — asleep, locked or off the network; not retrying"
DIE_CODE=1

probe_args() {   # <mode> <label>
    echo "-playbackProbe -probeWidth 5000 -probeHeight 5000 -probeLayers 5 -probeFrames 6 -probeMode $1 -probeLabel $2"
}

fresh_install() {   # <tree name>
    uninstall_fixture
    INSTALLED_FIXTURE=1
    xcrun devicectl device install app --device "$DEV" "$(app_of "$1")" >> "$OUT/devicectl.log" 2>&1 \
        || xcrun devicectl device install app --device "$DEV" "$(app_of "$1")" >> "$OUT/devicectl.log" 2>&1 \
        || { device_available || DIE_CODE=2; die "install of $1 failed (see devicectl.log)"; }
}

probe_run() {   # <tree name> <mode> <label>
    local t=$1 mode=$2 label=$3 start wall rc tmp f report LP WD
    fresh_install "$t"
    sleep 3
    rm -f "$OUT/$label.json"
    start=$SECONDS
    xcrun devicectl device process launch --device "$DEV" --terminate-existing --console "$FIX" -- \
        $(probe_args "$mode" "$label") > "$OUT/$label.console" 2>&1 & LP=$!
    ( sleep 600; kill $LP ) >/dev/null 2>&1 & WD=$!
    wait $LP; rc=$?
    pkill -P $WD 2>/dev/null; kill $WD 2>/dev/null; wait $WD 2>/dev/null
    wall=$((SECONDS - start))
    tmp=$(mktemp -d "$OUT/pull.XXXX")
    xcrun devicectl device copy from --device "$DEV" --domain-type appDataContainer --domain-identifier "$FIX" \
        --source Documents/Probe --destination "$tmp" >> "$OUT/devicectl.log" 2>&1
    f=$(find "$tmp" -name "playback-$label-*.json" | head -1)
    report=no
    [ -n "$f" ] && cp "$f" "$OUT/$label.json" && report=yes
    rm -rf "$tmp"
    sed -i '' "/^$label /d" "$RUNS"
    echo "$label time=$(date +%T) wall=$wall rc=$rc report=$report noisy=0" >> "$RUNS"
    log "$label wall=${wall}s rc=$rc report=$report"
    if grep -qiE "Locked|could not be, unlocked|not been unlocked" "$OUT/$label.console"; then
        DIE_CODE=2; die "$label: the iPad is locked"
    fi
}

done_run() { grep -qE "^$1 .* report=yes" "$RUNS"; }

if [ ! -f "$OUT/warmed" ]; then
    for t in base branch; do probe_run "$t" playback "warmup_$t"; done
    touch "$OUT/warmed"
fi

r=0
while [ "$r" -lt "$ROUNDS" ]; do   # not `seq 1 $ROUNDS`: macOS seq counts down, so ROUNDS=0 ran rounds 1 and 0
    r=$((r + 1))
    for mode in $MODES; do
        for t in base branch; do
            label=${t}_${mode}_r$r
            done_run "$label" && { log "$label already recorded"; continue; }
            probe_run "$t" "$mode" "$label"
        done
    done
done

# ---------------------------------------------------------------- report
python3 "$HERE/summarize.py" "$OUT" | tee "$OUT/summary.md"
python3 "$BRANCH_TREE/tools/probe-report.py" "$OUT"/base_*_r[0-9].json "$OUT"/branch_*_r[0-9].json > "$OUT/probe-report.txt" 2>&1
log "done: $OUT/summary.md"
