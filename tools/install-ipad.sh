#!/bin/bash
# **The one way a new build reaches the owner's iPad: past the ship gate.** (owner, Dec 8; docs/DEVICE.md)
#
#   tools/install-ipad.sh <path>/PaintSoftware.app
#
# The app must be a Release build for the iPad of a committed sha (its stamped PaintBuildCommit, no "+"), and
# `tools/ship-gate.sh <sha>` must be green for that sha — otherwise it refuses before touching the iPad. Then:
# codesign verified, the profile's expiry at least an hour away, the app copied to ~/PaintWork/device-<sha>-Release-<time>/,
# installed with devicectl (one retry: the first install often fails with NWError 54), and resign_state's four LAST_*
# fields rewritten together (docs/RESIGN.md) — the superseded device build deleted. A `.claude` hook refuses a bare
# `devicectl … install app` typed by an agent, and tools/resign/install.sh makes the old deploy.sh refuse.
# Exit 0 installed, 1 refused or failed, 2 the iPad unavailable, 64 usage. Sandbox off. bash 3.2.
set -u -o pipefail
TREE=$(cd "$(dirname "$0")/.." && pwd)
DEV=E3B83820-DF74-5042-B52B-0D5BA17E4877
OWNER_ID=Starg.PaintSoftware
CONFIG_DIR=$HOME/.config/paintapp
STATE=$CONFIG_DIR/resign_state
say() { echo "install-ipad: $*" >&2; }
refuse() { say "REFUSE — $*"; exit 1; }

[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: tools/install-ipad.sh <path>/PaintSoftware.app" >&2; exit 64; }
APP=$(cd "$1" && pwd)
PLIST=$APP/Info.plist
[ "$(plutil -extract CFBundleIdentifier raw "$PLIST" -o - 2>/dev/null)" = "$OWNER_ID" ] \
    || refuse "$APP is not $OWNER_ID (a test or fixture build never goes to the owner)"
STAMP=$(plutil -extract PaintBuildCommit raw "$PLIST" -o - 2>/dev/null)
case $STAMP in
    *+*|""|unknown) refuse "the app's stamped commit is '${STAMP:-none}': built from an uncommitted tree" ;;
esac
if [ -e "$APP/PaintSoftware.debug.dylib" ] || [[ $APP == *Debug-iphoneos* ]]; then refuse "$APP is a Debug build; only Release ships"; fi
SHA=$(git -C "$TREE" rev-parse --verify -q "$STAMP^{commit}") || refuse "commit $STAMP is not in $TREE (fetch it)"

# The gate first: nothing below runs without it.
"$TREE/tools/ship-gate.sh" "$SHA" || refuse "the ship gate is not green for ${SHA:0:8} — see the lines above"

source "$CONFIG_DIR/.env"
git -C "$PROJECT_DIR" cat-file -e "$SHA^{commit}" 2>/dev/null \
    || refuse "${SHA:0:8} is not in $PROJECT_DIR, which the auto-resigner rebuilds from — merge it to main and fetch first"
codesign --verify --deep --strict "$APP" || refuse "codesign does not verify $APP"
EXP=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw - -o -) \
    || refuse "no provisioning profile in $APP"
CRE=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract CreationDate raw - -o -)
EXP_EPOCH=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$EXP" +%s) || refuse "unreadable expiry $EXP"
[ $((EXP_EPOCH - $(date +%s))) -ge 3600 ] || refuse "the profile expires $EXP — expired or about to"

xcrun devicectl list devices 2>/dev/null | grep "$DEV" | grep -v unavailable | grep -qE "available \(paired\)|connected" \
    || { say "the iPad is not available (asleep, locked or off the network) — nothing installed"; exit 2; }

DEST=$HOME/PaintWork/device-${SHA:0:8}-Release-$(date -u +%Y%m%d%H%M)
mkdir -p "$DEST" && cp -R "$APP" "$DEST/" || refuse "could not copy the build to $DEST"
say "installing ${SHA:0:8} (profile to $EXP) from $DEST"
xcrun devicectl device install app --device "$DEV" "$DEST/PaintSoftware.app" \
    || { say "first install failed, retrying once"; xcrun devicectl device install app --device "$DEV" "$DEST/PaintSoftware.app"; } \
    || { rm -rf "$DEST"; refuse "devicectl could not install (docs/DEVICE.md: CoreDeviceError 1011, NWError 54)"; }

# resign_state's LAST_* together, the STAGED_* kept; then the superseded build deleted.
PREVIOUS=$(sed -n 's/^LAST_APP_PATH=//p' "$STATE" 2>/dev/null)
TMP=$(mktemp "$STATE.XXXXXX")
{ grep -v '^LAST_' "$STATE" 2>/dev/null
  echo "LAST_APP_PATH=$DEST/PaintSoftware.app"
  echo "LAST_SOURCE_SHA=$SHA"
  echo "LAST_PROFILE_EXPIRATION=$EXP"
  echo "LAST_PROFILE_CREATION=$CRE"; } > "$TMP" && mv -f "$TMP" "$STATE"
case $(dirname "${PREVIOUS:-/none}") in
    "$HOME"/PaintWork/device-*) [ "$(dirname "$PREVIOUS")" != "$DEST" ] && rm -rf "$(dirname "$PREVIOUS")" && say "deleted $(dirname "$PREVIOUS")" ;;
esac
say "installed ${SHA:0:8}; resign_state names it"
