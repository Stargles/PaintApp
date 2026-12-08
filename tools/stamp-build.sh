#!/bin/bash
# Build phase: stamps the built Info.plist with the commit and time this binary was built from.
# Writes only into the built product, never a tracked file. CFBundleVersion = commit count (monotonic).
#
# Two traps, both MEASURED Dec 7 on device builds into a reused DerivedData (BUGS.md, closed):
# - **Order.** The phase lists $(TARGET_BUILD_DIR)/$(INFOPLIST_PATH) as an input (both targets, project.pbxproj).
#   Without it nothing ordered it after ProcessInfoPlistFile, which then rewrote the plist unstamped (CFBundleVersion 1).
# - **The seal.** Xcode does not know this phase changes the plist, so on an incremental build its CodeSign step is
#   skipped and the bundle's signature no longer matches its Info.plist (`codesign --verify`: "invalid Info.plist").
#   The simulator does not care; the iPad does: the UI test bundle failed to load ("code signature invalid"), and the
#   same broken seal on the app is the INFERRED reason the `.tests` app died at launch ("Failed to get launch progress").
#   So a bundle that already carries a signature is re-signed here with the same identity and metadata; when Xcode's
#   own CodeSign does run afterwards it simply signs again.
set -u
PLIST="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
[ -f "$PLIST" ] || { echo "stamp-build: no $PLIST"; exit 1; }
cd "$SRCROOT" || exit 1
SHA=$(git rev-parse --short=8 HEAD 2>/dev/null || echo unknown)
COUNT=$(git rev-list --count HEAD 2>/dev/null || echo 1)
DIRTY=""
if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then DIRTY="+"; fi
WHEN=$(LC_ALL=C date "+%b %-d %H:%M")
LABEL="Build ${SHA}${DIRTY} · ${WHEN}"
PB=/usr/libexec/PlistBuddy
set_key() { "$PB" -c "Set :$1 $2" "$PLIST" 2>/dev/null || "$PB" -c "Add :$1 string $2" "$PLIST"; }
set_key CFBundleVersion "$COUNT"
set_key PaintBuildCommit "${SHA}${DIRTY}"
"$PB" -c "Delete :PaintBuildLabel" "$PLIST" 2>/dev/null
"$PB" -c "Add :PaintBuildLabel string $LABEL" "$PLIST"
echo "stamp-build: $LABEL (CFBundleVersion $COUNT)"

# ---- re-seal (see the header). Nothing to do for an unsigned bundle (a clean build signs after this phase).
resign() {   # <bundle>
    codesign -d "$1" >/dev/null 2>&1 || return 0
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --preserve-metadata=identifier,entitlements,flags,runtime \
        --generate-entitlement-der --timestamp=none "$1" || { echo "stamp-build: error: could not re-sign $1"; exit 1; }
    codesign --verify --strict "$1" || { echo "stamp-build: error: $1 does not verify after re-signing"; exit 1; }
    echo "stamp-build: re-signed $1"
}
if [ "${CODE_SIGNING_ALLOWED:-YES}" = YES ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    BUNDLE="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
    resign "$BUNDLE"   # not the UI-test runner around it: Xcode never re-seals it after signing the bundle either
fi
