#!/usr/bin/env python3
"""
recording-scene.py — print what an in-app recording says the scene was: the build and machine, then every
layer-stack snapshot as a table (a `+` marks a row that changed since the last snapshot), the editor, the
canvas presentation, each vector layer's element counts per cel, the timeline's baked-frame bar, the loop and
Move selection, the undo and redo stacks, notices and memory refusals, in time order. A recording from before the scene was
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


def mib(n):
    return f"{n / 1048576:.2f}MiB" if n >= 1 << 20 else f"{n / 1024:.1f}KiB" if n >= 1024 else f"{n}B"


def rect(r):
    return "(" + ",".join(f"{v:g}" for v in r) + ")" if r else "-"


def taken(rows, names):
    return ", ".join(f"{names.get(t['layer'], t['layer'][:8])}:"
                     f"{'raster' if t['elements'] is None else str(t['elements']) + ' elements'}" for t in rows) or "none"


def elements_lines(e, names):
    cels = e["cels"]
    total = {k: sum(c[k] for c in cels) for k in ("strokes", "fills", "images", "texts", "videos", "streams")}
    yield (f"elements {names.get(e['layer'], e['layer'][:8])}: {len(cels)} vector cels, "
           + " ".join(f"{k}={v}" for k, v in total.items() if v or k == "strokes"))
    for c in cels:
        yield f"    cel {c['cel'][:8]} " + " ".join(f"{k}={v}" for k, v in c.items() if k != "cel" and (v or k == "strokes"))


def bake_line(e):
    state = "all baked" if not e["unbaked"] else (
        f"unbaked={e['unbaked']} (queued={e['queued'] or '-'} noKey={e['noKey'] or '-'} noFile={e['noFile'] or '-'})")
    return (f"bakeBar frames={e['frames']} baker={e['baker']}{' SUSPENDED' if e['suspended'] else ''}"
            f"{' baking' if e['baking'] else ''} {state}")


def selection_lines(e, names):
    loop, move, piece = e.get("selection"), e.get("move"), e.get("piece")
    head = (f"selection mode={e['selectionMode']} membership={e['membership']} scope={e['layerScope']} "
            f"transform={e['transformMode']}{' subtract' if e['subtracts'] else ''}")
    if not (loop or move or piece or e.get("openLassoPoints") is not None):
        yield head + " (nothing selected)"
        return
    yield head
    if e.get("openLassoPoints") is not None:
        yield f"    open lasso: {e['openLassoPoints']} points"
    if loop:
        objects = loop.get("objects")
        kind = f"tapped set of {len(objects['elements'])}" if objects else "drawn region"
        bounds = loop["bounds"]
        flat = [v for pair in bounds for v in pair] if bounds and isinstance(bounds[0], list) else bounds
        yield f"    loop: {kind} bounds={rect(flat)}" + (f" takes {taken(e['takes'], names)}" if not move else "")
    if move:
        yield (f"    Move: bounds={rect(e['moveBounds'])} elements={e['moveElements']} takes {taken(e['moveTakes'], names)}"
               f"{' spanning layers' if move.get('spansLayers') else ''}{' folder' if move.get('folder') else ''}"
               f" nudges={move.get('nudges')}")
    if piece:
        yield f"    floating piece: {next(iter(piece['kind']), piece['kind']) if isinstance(piece['kind'], dict) else piece['kind']} " \
              f"mode={piece['mode']} bounds={rect(e.get('pieceBounds'))} from layer {names.get(piece['sourceLayerID'], piece['sourceLayerID'][:8])}"


def undo_lines(e):
    def step(s):
        extra = f" pictures={mib(s['pictures'])}" if s["pictures"] else ""
        extra += f" disk={mib(s['disk'])}" if s["disk"] else ""
        return f"{s['label']} cost={mib(s['cost'])}{extra}"
    total = sum(s["cost"] + s["pictures"] for s in e["undo"] + e["redo"])
    yield f"undo {e['undoCount']} steps, redo {e['redoCount']}, {mib(total)} held in all"
    for name in ("undo", "redo"):
        for index, s in enumerate(e[name]):
            yield f"    {name}[{index}] {step(s)}"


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
    names = {}
    for e in events:
        kind, t = e.get("event"), e.get("t")
        if kind == "scene":
            names = {layer.get("id"): layer["name"] for layer in e["layers"]}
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
        elif kind in ("elements", "bakeBar", "selection", "undo"):
            lines = {"elements": lambda: elements_lines(e, names), "bakeBar": lambda: [bake_line(e)],
                     "selection": lambda: selection_lines(e, names), "undo": lambda: undo_lines(e)}[kind]()
            for index, line in enumerate(lines):
                print(f"[{t:>8}s] {line}" if index == 0 else line)
        elif kind == "model" and e.get("key") == "rasterizeBlockPrompt":
            print(f"[{t:>8}s] 'Rasterize this block?' {e['value']}")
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
