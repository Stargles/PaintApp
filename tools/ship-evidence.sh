#!/bin/bash
# Sourced by the scripts that make the ship bar's evidence (tools/ipad-test.sh, tools/playcheck.sh). With
# SHIP_EVIDENCE=<name> set, `ship_record` files a run's result in the build's evidence folder for tools/ship-gate.sh:
#
#   <dir>/<name>.xcresult   the result bundle, copied
#   <dir>/<name>.meta       who made it: the tree's sha and whether it was clean, the configuration, the destination,
#                           the exit code, the selectors and the time — written by the script that ran it, so the
#                           gate never takes a hand-made file's word for which build ran where
#   <dir>/<name>.<ext>      any extra file (a log) passed after the result
#
# <dir> is SHIP_DIR, default ~/PaintWork/ship-<this tree's sha, 8 characters>. A comparison run of another tree (the
# sweep's installed build) sets SHIP_DIR to the build's folder; its meta still names its own sha. <name> may hold a
# slash (sweep/base-1). Without SHIP_EVIDENCE nothing is filed. bash 3.2.

ship_record() {   # ship_record <tree> <xcresult> <config> <destination> <rc> <selectors> [extra file…]
    [ -n "${SHIP_EVIDENCE:-}" ] || return 0
    local tree=$1 result=$2 config=$3 dest=$4 rc=$5 selectors=$6
    shift 6
    local sha dirty dir base f
    sha=$(git -C "$tree" rev-parse HEAD 2>/dev/null) || { echo "ship-evidence: no git sha in $tree" >&2; return 1; }
    dirty=0
    [ -z "$(git -C "$tree" status --porcelain --untracked-files=no 2>/dev/null)" ] || dirty=1
    dir=${SHIP_DIR:-$HOME/PaintWork/ship-${sha:0:8}}
    base=$dir/$SHIP_EVIDENCE
    mkdir -p "$(dirname "$base")" || return 1
    rm -rf "$base.xcresult" "$base.meta"
    [ -d "$result" ] && cp -R "$result" "$base.xcresult"
    for f in "$@"; do [ -f "$f" ] && cp "$f" "$base.${f##*.}"; done
    {
        echo "name=$SHIP_EVIDENCE"
        echo "sha=$sha"
        echo "dirty=$dirty"
        echo "config=$config"
        echo "dest=$dest"
        echo "rc=$rc"
        echo "selectors=$selectors"
        echo "finished=$(date +%s)"
    } > "$base.meta"
    echo "ship-evidence: filed $SHIP_EVIDENCE for ${sha:0:8} (dirty=$dirty, $config, $dest, rc $rc) in $dir" >&2
    [ "$dirty" = 0 ] || echo "ship-evidence: WARNING — the tree had uncommitted changes; ship-gate refuses this run" >&2
}
