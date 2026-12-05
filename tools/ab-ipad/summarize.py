#!/usr/bin/env python3
"""One table for the TODO (18) A/B: axis, base median, branch median, delta, noise, verdict.

    summarize.py <run-dir> [--keep-noisy]

Reads `<base|branch>_<mode>_r<N>.json` (PlaybackProbe), `.csv` (sim-footprint-sampler.sh), `runs.txt`
and `<tree>_ink_r<N>.log`. Also reads the Dec 3 evidence folders (their `ab_` prefix, no `ab` block).

Noise is the wider of the two sides' own spread (max - min), never below a small floor per unit: a
difference of medians inside it is "equal". Runs marked noisy=1 in runs.txt are left out.
"""
import glob
import json
import math
import os
import re
import sys

M = 1048576
NEVER = math.inf
MEMORY_NOTICES = ("fillNeedsMoreMemory", "outOfMemoryToDraw", "workNeedsMoreMemory", "undoHistoryTrimmed")


def median(values):
    v = sorted(values)
    n = len(v)
    if not n:
        return None
    return v[n // 2] if n % 2 else (v[n // 2 - 1] + v[n // 2]) / 2


def spread(values):
    finite = [v for v in values if v != NEVER]
    return max(finite) - min(finite) if len(finite) > 1 else 0


def runs_meta(d):
    meta = {}
    path = os.path.join(d, "runs.txt")
    if os.path.exists(path):
        for line in open(path):
            parts = line.split()
            if parts and "=" not in parts[0]:
                meta[parts[0]] = dict(p.split("=", 1) for p in parts[1:] if "=" in p)
    return meta


def sampler(path):
    """(median of the last ten app samples, the kernel's peak) in MiB from a sampler csv."""
    now, peak = [], []
    if os.path.exists(path):
        for line in open(path):
            f = line.strip().split(",")
            if len(f) >= 5 and f[3][:1].isdigit():
                now.append(float(f[3]))
                peak.append(float(f[4]))
    return (median(now[-10:]), max(peak)) if now else (None, None)


def probe_metrics(report, csv_path):
    fp = report.get("footprintBytes", {})
    samples = fp.get("samples") or []
    ab = report.get("ab") or {}
    first = ab.get("bakeSampleCount")
    in_mode = samples[first:] if first is not None else []
    csv_steady, csv_peak = sampler(csv_path)
    kernel = ab.get("kernelPeakBytes") or report.get("kernelPeakBytes")
    bursts = [b["ms"] for b in report.get("burstDetail") or []]
    m = {
        "bake": report["bakeWaitSeconds"] / max(1, report.get("frames", 1)) if report.get("bakeCompleted") else NEVER,
        "kernel_peak": kernel / M if kernel else csv_peak,
        "mode_peak": max(in_mode) / M if in_mode else None,
        "steady": median(samples[-10:]) / M if samples else None,
        "steady_sampler": csv_steady,
        "end": fp["atEnd"] / M if "atEnd" in fp else None,
        "stall_max": max(bursts, default=0),
        "main_busy": (report.get("attribution") or {}).get("mainBusyMs"),
        "fps": report.get("fpsFromIntervals") or None,
        "tick_p90": (report.get("intervalMs") or {}).get("p90") or None,
    }
    if ab:
        notices = ab.get("notices") or {}
        m["notices"] = sum(notices.values())
        m["memory_notices"] = sum(notices.get(k, 0) for k in MEMORY_NOTICES)
        m["refusals"] = ab.get("refusals")
        # Like with like (TODO 18): the branch's onion ghost asks the budget (R2) where base never asked
        # at all, so its deferrals have no counterpart in base. Counted apart by the asker's stack; a
        # build without `refusalStacks` (base) counts every refusal here.
        ghost = sum(n for stack, n in (ab.get("refusalStacks") or {}).items() if "OnionSkin" in stack)
        m["refusals_shared"] = None if ab.get("refusals") is None else ab["refusals"] - ghost
        m["ghost_deferrals"] = ghost
    # The decoded-frame ring's frames (census `heldBy:DecodedFrameRing=`, MiB): evictable (`.unlikely`) frames
    # a finished bake leaves to decode. A build whose bake never finishes holds none, so steady is also given
    # without them. A build with no census (base) has no ring figure and is shown raw.
    held = re.search(r"DecodedFrameRing=(\d+)", ((report.get("memory") or {}).get("census") or ""))
    if m.get("steady") is not None:
        m["steady_minus_ring"] = m["steady"] - (int(held.group(1)) if held else 0)
        m["evictions"] = ab.get("evictions")
        m["_codes"] = notices
    for p in report.get("phases", []):
        if p["phase"] == "editCommit":
            m["commit_p50"] = p["p50Ms"]
    undo = [u["pressToRestoreMs"] for u in report.get("undoPictures", []) if u.get("pressToRestoreMs") is not None]
    if undo:
        m["undo_max"] = max(undo)
    return m


def ink_metrics(path):
    strokes, periods = [], []
    for line in open(path, errors="replace"):
        hit = re.match(r"ABFIRSTINK stroke=(\d+) ms=(-?\d+) period=(\d+)", line)
        if hit:
            ms = float(hit.group(2))
            strokes.append(NEVER if ms < 0 else ms)
            periods.append(float(hit.group(3)))
    if not strokes:
        return None
    return {"ink_first": strokes[0], "ink_median": median(strokes), "ink_period": median(periods)}


def load(d, keep_noisy):
    meta = runs_meta(d)
    data = {}          # (tree, mode) -> [metrics]
    lost = {}          # (tree, mode) -> [labels without a result]
    noisy = []
    labels = set(meta)
    for path in glob.glob(os.path.join(d, "*.json")):
        labels.add(os.path.basename(path)[:-5])
    for label in sorted(labels):
        hit = re.match(r"^(?:ab_)?(base|branch)_([a-z]+)_r(\d+)$", label)
        if not hit:
            continue
        tree, mode = hit.group(1), hit.group(2)
        if meta.get(label, {}).get("noisy") == "1":
            noisy.append(label)
            if not keep_noisy:
                continue
        path = os.path.join(d, label + (".log" if mode == "ink" else ".json"))
        m = None
        if os.path.exists(path):
            m = ink_metrics(path) if mode == "ink" else probe_metrics(
                json.load(open(path)), os.path.join(d, label + ".csv"))
        if m is None:
            lost.setdefault((tree, mode), []).append(label)
        else:
            data.setdefault((tree, mode), []).append(m)
    return meta, data, lost, noisy


def fmt(v, digits):
    if v is None:
        return "-"
    if v == NEVER:
        return "never"
    return f"{v:.{digits}f}"


def verdict(base, branch, floor, higher_is_better):
    a, b = median(base), median(branch)
    if a == NEVER or b == NEVER:
        if a == b:
            return "equal (both never)", None, None
        return ("branch better" if a == NEVER else "branch worse"), None, None
    noise = max(floor, spread(base), spread(branch))
    delta = b - a
    if abs(delta) <= noise:
        return "equal within noise", delta, noise
    better = delta > 0 if higher_is_better else delta < 0
    return ("branch better" if better else "branch worse"), delta, noise


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        sys.exit(__doc__)
    d = args[0]
    meta, data, lost, noisy = load(d, "--keep-noisy" in sys.argv)

    def values(tree, modes, key):
        return [m[key] for mode in modes for m in data.get((tree, mode), []) if m.get(key) is not None]

    modes = [m for m in ("playback", "scrub", "edit", "fill", "effect") if any(k[1] == m for k in data)]
    plain = [m for m in modes if m != "effect"]
    rows = []   # (axis, modes, key, digits, floor, higher_is_better)

    def row(axis, mode_list, key, digits=0, floor=0, higher=False):
        rows.append((axis, mode_list, key, digits, floor, higher))

    row("plain bake, s/frame", plain, "bake", 2, 0.02)
    if "effect" in modes:
        row("graded bake (effect mode), s/frame", ["effect"], "bake", 2, 0.02)
    if "playback" in modes:
        row("play: steady, MiB (last 10 probe samples)", ["playback"], "steady", floor=10)
        row("play: steady, MiB (last 10 sampler s)", ["playback"], "steady_sampler", floor=10)
        row("play: peak, MiB (kernel, bake included)", ["playback"], "kernel_peak", floor=10)
    if "scrub" in modes:
        row("scrub: steady, MiB (last 10 probe samples)", ["scrub"], "steady", floor=10)
        row("scrub: steady, MiB (last 10 sampler s)", ["scrub"], "steady_sampler", floor=10)
        row("scrub: peak while scrubbing, MiB", ["scrub"], "mode_peak", floor=10)
        row("scrub: peak, MiB (kernel)", ["scrub"], "kernel_peak", floor=10)
        row("scrub: at end, MiB", ["scrub"], "end", floor=10)
    if "edit" in modes:
        row("edit: peak, MiB (kernel)", ["edit"], "kernel_peak", floor=10)
        row("edit: peak while editing, MiB (probe samples)", ["edit"], "mode_peak", floor=10)
        row("edit: steady, MiB", ["edit"], "steady", floor=10)
    for mode in ("fill", "effect"):
        if mode in modes:
            row(f"{mode}: peak, MiB (kernel)", [mode], "kernel_peak", floor=10)
            row(f"{mode}: steady, MiB", [mode], "steady", floor=10)
            if mode == "effect":   # base's graded bake never finishes, so it holds no ring; elsewhere both do
                row(f"{mode}: steady less the decoded-frame ring, MiB", [mode], "steady_minus_ring", floor=10)
    period = median(values("base", ["ink"], "ink_period") + values("branch", ["ink"], "ink_period")) or 30
    row("first ink after press, ms (stroke 1)", ["ink"], "ink_first", floor=period)
    row("first ink after press, ms (median of 3 strokes)", ["ink"], "ink_median", floor=period)
    for mode in modes:
        row(f"{mode}: notices raised", [mode], "notices")
        row(f"{mode}: memory notices", [mode], "memory_notices")
        row(f"{mode}: memory refusals", [mode], "refusals")
        row(f"{mode}: memory refusals at asks both builds make", [mode], "refusals_shared")
        row(f"{mode}: onion-ghost R2 deferrals (branch only)", [mode], "ghost_deferrals")
    for mode in modes:
        row(f"{mode}: longest main-thread stall, ms", [mode], "stall_max", floor=8)
        row(f"{mode}: main thread busy, ms", [mode], "main_busy", floor=20)
    if "playback" in modes:
        row("play: fps", ["playback"], "fps", 1, 0.5, True)
        row("play: tick interval p90, ms", ["playback"], "tick_p90", 1, 2)
    if "edit" in modes:
        row("edit: stroke commit p50, ms", ["edit"], "commit_p50", 1, 1)
        row("edit: undo press to restore, max ms", ["edit"], "undo_max", 1, 1)

    meta_path = os.path.join(d, "meta.txt")
    if os.path.exists(meta_path):
        print("".join("- " + line for line in open(meta_path)))
    print("| axis | base median | branch median | delta | noise | n base/branch | verdict |")
    print("|---|---|---|---|---|---|---|")
    for axis, mode_list, key, digits, floor, higher in rows:
        base, branch = values("base", mode_list, key), values("branch", mode_list, key)
        n = f"{len(base)}/{len(branch)}"
        if not base or not branch:
            if base or branch:
                print(f"| {axis} | {fmt(median(base), digits)} | {fmt(median(branch), digits)} | - | - | {n} | not comparable |")
            else:
                print(f"| {axis} | - | - | - | - | {n} | not recorded |")
            continue
        word, delta, noise = verdict(base, branch, floor, higher)
        if min(len(base), len(branch)) < 3:
            word += " (n<3)"
        sign = "-" if delta is None else f"{delta:+.{digits}f}"
        print(f"| {axis} | {fmt(median(base), digits)} | {fmt(median(branch), digits)} | {sign} | "
              f"{fmt(noise, digits) if noise is not None else '-'} | {n} | {word} |")

    print()
    for (tree, mode), labels in sorted(lost.items()):
        print(f"- NO RESULT ({tree}, {mode}): {', '.join(labels)} — a crash, a hang or a failed test; read its console/log.")
    codes = {}
    for (tree, mode), ms in data.items():
        for m in ms:
            for code, count in m.get("_codes", {}).items():
                codes[(tree, mode, code)] = codes.get((tree, mode, code), 0) + count
    for (tree, mode, code), count in sorted(codes.items()):
        print(f"- notice {code}: {count} ({tree}, {mode}, all rounds)")
    idles = [float(m[k]) for m in meta.values() for k in ("idle", "idle_after") if re.match(r"^[\d.]+$", m.get(k, ""))]
    if idles:
        print(f"- CPU idle across runs: {min(idles):.0f}-{max(idles):.0f} % (median {median(idles):.0f} %)")
    if noisy:
        kept = "kept (--keep-noisy)" if "--keep-noisy" in sys.argv else "left out"
        print(f"- runs ending outside the idle band, {kept}: {', '.join(noisy)}")


if __name__ == "__main__":
    main()
