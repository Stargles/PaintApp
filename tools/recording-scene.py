#!/usr/bin/env python3
"""
recording-scene.py — print what an in-app recording says the scene was: the build and machine, then every
layer-stack snapshot as a table (a `+` marks a row that changed since the last snapshot), the editor, the
canvas presentation, the sound rows (each track's level, mute and solo, each clip's file, frame, crop, gain
and fades), each vector layer's element counts per cel, the timeline's baked-frame bar, the loop and
Move selection, the undo and redo stacks, notices and memory refusals, in time order. A recording from before the scene was
recorded says so.

    tools/recording-scene.py recording-20261203-190159-<uuid>.jsonl [--full] [--keys DIR]

`--full` also prints every undo step in every snapshot (otherwise only the ones that changed) and each
snapshot's layers as raw JSON: every property of every layer, as the model holds
it (cels are in the `celTable` events, the tools in `tools`, folders in `scene.folders`). `--keys DIR` writes each
interpolation key drawing (`keyDrawing`: the strokes an in-between is made from, in the saved format) to
`DIR/key-<cel>-v<version>.json`, which `KeyDrawingText.elements(from:)` reads back as a test fixture.
"""
import json
import os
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


def seconds(t):
    """A recorded `SourceTime` ({value, timescale}) as a number."""
    return t["value"] / t["timescale"] if isinstance(t, dict) and t.get("timescale") else t


def sound_lines(tracks):
    """The sound rows (FILM_AND_SOUND.md §2.6): one line per track, one per clip under it."""
    lines = []
    for track in tracks or []:
        flags = (" MUTED" if track.get("isMuted") else "") + (" SOLO" if track.get("isSolo") else "")
        lines.append(f'sound {track.get("name")!r} vol={track.get("volume", 0):g}dB{flags} clips={len(track.get("clips", []))}')
        for clip in track.get("clips", []):
            asset = clip.get("asset")
            name = asset.get("fileName") if isinstance(asset, dict) else asset
            lines.append(f'    clip frame={seconds(clip.get("start")):g} file={name} '
                         f'in={seconds(clip.get("sourceIn")):g}s out={seconds(clip.get("sourceOut")):g}s '
                         f'gain={clip.get("gain", 0):g}dB fades={seconds(clip.get("fadeIn")):g}/{seconds(clip.get("fadeOut")):g}s')
    return lines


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
        b = loop["bounds"]  # a CGRect as reflected: {origin, size}, or [[x, y], [w, h]]
        flat = ([b["origin"]["x"], b["origin"]["y"], b["size"]["width"], b["size"]["height"]] if isinstance(b, dict)
                else [v for pair in b for v in pair])
        yield f"    loop: {kind} bounds={rect(flat)}" + (f" takes {taken(e['takes'], names)}" if not move else "")
    if move:
        yield (f"    Move: bounds={rect(e['moveBounds'])} elements={e['moveElements']} takes {taken(e['moveTakes'], names)}"
               f"{' spanning layers' if move.get('spansLayers') else ''}{' folder' if move.get('folder') else ''}"
               f" nudges={move.get('nudges')}")
    if piece:
        yield f"    floating piece: {next(iter(piece['kind']), piece['kind']) if isinstance(piece['kind'], dict) else piece['kind']} " \
              f"mode={piece['mode']} bounds={rect(e.get('pieceBounds'))} from layer {names.get(piece['sourceLayerID'], piece['sourceLayerID'][:8])}"


def undo_lines(e, previous, full):
    def step(s):
        extra = f" pictures={mib(s['pictures'])}" if s["pictures"] else ""
        extra += f" disk={mib(s['disk'])}" if s["disk"] else ""
        return f"{s['label']} cost={mib(s['cost'])}{extra}"
    total = sum(s["cost"] + s["pictures"] for s in e["undo"] + e["redo"])
    yield f"undo {e['undoCount']} steps, redo {e['redoCount']}, {mib(total)} held in all"
    for name in ("undo", "redo"):
        old = previous.get(name, [])
        same = 0 if full else next((i for i, (a, b) in enumerate(zip(old, e[name])) if a != b), min(len(old), len(e[name])))
        if same:
            kinds = {}
            for s in e[name][:same]:
                kinds[s["label"]] = kinds.get(s["label"], 0) + 1
            yield f"    {name}[0..{same - 1}] unchanged: " + " ".join(f"{k}x{v}" for k, v in kinds.items())
        for index in range(same, len(e[name])):
            yield f"    {name}[{index}] {step(e[name][index])}"


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    events, bad = load(sys.argv[1])
    full = "--full" in sys.argv
    keys_dir = sys.argv[sys.argv.index("--keys") + 1] if "--keys" in sys.argv else None
    header = next((e for e in events if e.get("event") == "header"), {})
    print("build", header.get("app"), "| commit", header.get("git"), "| device", header.get("device"), header.get("os"),
          "| physical", header.get("physicalMemoryMiB"), "MiB | app limit", header.get("appLimitMiB"),
          "MiB | budget", header.get("memoryBudgetMiB"), "MiB | canvas", header.get("canvasW"), "x", header.get("canvasH"))
    if not any(e.get("event") == "scene" for e in events):
        print("no scene snapshots: this recording predates the scene being recorded")
    last_rows = None
    last_sound = None
    names = {}
    last_undo = {}
    for e in events:
        kind, t = e.get("event"), e.get("t")
        if kind == "scene":
            names = {layer.get("id"): layer["name"] for layer in e["layers"]}
            rows = [row(layer) for layer in e["layers"]]
            print(f"\n[{t:>8}s] scene ({e.get('cause')}) playing={e['isPlaying']} active={e['currentLayerIndex']}"
                  f" folders={len(e['folders'])} project={e['project']!r} canvas={e['canvasSize']}")
            for line in rows:
                print(("  + " if last_rows is not None and line not in last_rows else "    ") + line)
            sound = sound_lines(e.get("soundTracks"))
            for line in sound:
                print(("  + " if last_sound is not None and line not in last_sound else "    ") + line)
            if full:
                print(json.dumps(e["layers"], indent=1))
            last_rows = rows
            last_sound = sound
        elif kind == "editor":
            s = e["state"]
            print(f"[{t:>8}s] editor frame={s['currentFrame']} layer={str(s['selectedLayerID'])[:8]} "
                  f"folder={str(s['selectedFolderID'])[:8]} loop={s['isLoopEnabled']} onion={s['isOnionSkinEnabled']}")
        elif kind in ("elements", "bakeBar", "selection", "undo"):
            lines = {"elements": lambda: elements_lines(e, names), "bakeBar": lambda: [bake_line(e)],
                     "selection": lambda: selection_lines(e, names), "undo": lambda: undo_lines(e, last_undo, full)}[kind]()
            for index, line in enumerate(lines):
                print(f"[{t:>8}s] {line}" if index == 0 else line)
            if kind == "undo":
                last_undo = e
        elif kind == "keyDrawing":
            ink = e.get("ink") or {}
            slots = (ink.get("drawing") or {}).get("elements", [])
            strokes = sum(1 for slot in slots if slot.get("kind") == "stroke")
            print(f"[{t:>8}s] keyDrawing {names.get(e['layer'], e['layer'][:8])} cel {e['cel'][:8]} v{e['version']}: "
                  f"{strokes} strokes, {len(slots) - strokes} other (in-between key; --keys DIR writes it out)")
            if keys_dir:
                os.makedirs(keys_dir, exist_ok=True)
                with open(os.path.join(keys_dir, f"key-{e['cel'][:8]}-v{e['version']}.json"), "w") as out:
                    json.dump(ink, out)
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
