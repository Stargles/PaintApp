#!/usr/bin/env python3
"""
recording-scene.py — print what an in-app recording says the scene was: the build and machine, then every
layer-stack snapshot as a table (a `+` marks a row that changed since the last snapshot), the editor, the
canvas presentation, notices and memory refusals, in time order. A recording from before the scene was
recorded says so.

    tools/recording-scene.py recording-20261203-190159-<uuid>.jsonl [--full]

`--full` also prints each snapshot's layers as raw JSON: every property of every layer, as the model holds
it (cels are in the `celTable` events, the tools in `tools`, folders in `scene.folders`).
"""
import json
import sys


def load(path):
    events, bad = [], 0
    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            raw = raw.strip()
            if not raw:
                continue
            try:
                events.append(json.loads(raw))
            except json.JSONDecodeError:
                bad += 1  # a truncated last line is what a kill leaves
    return events, bad


def row(layer):
    mask = layer.get("alphaMask")
    effect = layer.get("effect")
    parts = [
        f'{layer["index"]:>2}{"*" if layer.get("active") else " "}',
        repr(layer["name"]), layer["kind"], layer["blendMode"], f'op={layer["opacity"]:g}',
        "visible" if layer["isVisible"] else "HIDDEN",
    ]
    if layer.get("parentFolderID"):
        parts.append("folder=" + layer["parentFolderID"][:8])
    if mask:
        sources = [next(iter(s)) + ":" + str(next(iter(s.values())))[:8] for s in mask["sources"]]
        parts.append(f"mask={sources}{' invert' if mask['invert'] else ''}{'' if mask['isEnabled'] else ' off'}")
    if effect:
        parts.append("effect=" + next(iter(effect)))
    if layer.get("effectTracks") or layer.get("channelTracks") or layer.get("keyframeMarks"):
        parts.append("keyed")
    cels = layer.get("cels")
    parts.append(f'cels={cels.get("$count", "?") if isinstance(cels, dict) else "?"}')
    return "  ".join(str(p) for p in parts)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    events, bad = load(sys.argv[1])
    full = "--full" in sys.argv
    header = next((e for e in events if e.get("event") == "header"), {})
    print("build", header.get("app"), "| commit", header.get("git"), "| device", header.get("device"), header.get("os"),
          "| physical", header.get("physicalMemoryMiB"), "MiB | app limit", header.get("appLimitMiB"),
          "MiB | budget", header.get("memoryBudgetMiB"), "MiB | canvas", header.get("canvasW"), "x", header.get("canvasH"))
    if not any(e.get("event") == "scene" for e in events):
        print("no scene snapshots: this recording predates the scene being recorded")
    last_rows = None
    for e in events:
        kind, t = e.get("event"), e.get("t")
        if kind == "scene":
            rows = [row(layer) for layer in e["layers"]]
            print(f"\n[{t:>8}s] scene ({e.get('cause')}) playing={e['isPlaying']} active={e['currentLayerIndex']}"
                  f" folders={len(e['folders'])} project={e['project']!r} canvas={e['canvasSize']}")
            for line in rows:
                print(("  + " if last_rows is not None and line not in last_rows else "    ") + line)
            if full:
                print(json.dumps(e["layers"], indent=1))
            last_rows = rows
        elif kind == "editor":
            s = e["state"]
            print(f"[{t:>8}s] editor frame={s['currentFrame']} layer={str(s['selectedLayerID'])[:8]} "
                  f"folder={str(s['selectedFolderID'])[:8]} loop={s['isLoopEnabled']} onion={s['isOnionSkinEnabled']}")
        elif kind == "canvasState":
            print(f"[{t:>8}s] canvas presentation={e['presentation']} bakeCurrent={e['bakeCurrent']} "
                  f"frameBaked={e['frameBaked']} playing={e['playing']} frame={e['frame']}")
        elif kind == "notice":
            print(f"[{t:>8}s] NOTICE {'(failure) ' if e.get('failure') else ''}{e.get('code')}: {e.get('message')}")
        elif kind == "memory":
            print(f"[{t:>8}s] memory refusals={e['refusals']} evictions={e['evictions']} held={e['heldMiB']}MiB "
                  f"budget={e['budgetMiB']}MiB footprint={e['footprintMiB']}MiB bySite={e['bySite']}")
        elif kind == "memoryPressure":
            print(f"[{t:>8}s] MEMORY PRESSURE {e.get('level')}")
    if bad:
        print(f"\n({bad} unreadable line(s): the file was cut off)")


if __name__ == "__main__":
    main()
