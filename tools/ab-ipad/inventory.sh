#!/bin/bash
# inventory.sh <before|after> — read-only gallery index of the owner's app (ProjectExport, -exportProject, no name).
set -u
DEV=E3B83820-DF74-5042-B52B-0D5BA17E4877
D=${OUT:-$HOME/PaintWork/ab-ipad-run}/inventory/$1; mkdir -p "$D"
xcrun devicectl device process launch --device "$DEV" --terminate-existing --console Starg.PaintSoftware -- -exportProject > "$D/export.console" 2>&1 & LP=$!
( sleep 120; kill $LP ) >/dev/null 2>&1 & WD=$!
wait $LP; pkill -P $WD 2>/dev/null; kill $WD 2>/dev/null
xcrun devicectl device copy from --device "$DEV" --domain-type appDataContainer --domain-identifier Starg.PaintSoftware \
  --source Documents/Export/index.json --destination "$D/index.json" > "$D/copy.log" 2>&1
python3 -c "import json,sys; d=json.load(open(sys.argv[1])); p=d['projects'] if isinstance(d,dict) and 'projects' in d else d; print(len(p),'projects')" "$D/index.json"
