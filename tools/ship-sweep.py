"""Check the two Release runs per build against the installed app and the original timings."""

import csv
import io
import math
import re
import subprocess
import sys
from pathlib import Path

# MEASURED on iPad 9, Dec 11. The 5e5bf15a graft (46cff4ed) could not finish
# correctly. Preserve total_s for correct rows and the failure itself otherwise.
# Source: ship-2a190970/sweep/base-{1,2}.xcresult, TOOLSCENE and HIDESCENE CSVs.
# These are also the mandatory steps, so losing the same row on both sides is red.
HISTORY = {
    "TOOLSCENE/layer-select-other": (2.06, 1.89),
    "TOOLSCENE/layer-select-back": (2.01, 1.88),
    "TOOLSCENE/tool-to-eraser": (1.77, 1.75),
    "TOOLSCENE/tool-to-brush": (1.74, 1.74),
    "TOOLSCENE/pen-stroke": ('wrong', 'never'),
    "TOOLSCENE/pen-undo": (7.61, 'wrong'),
    "TOOLSCENE/pen-redo": (5.88, 5.57),
    "TOOLSCENE/eraser-cut": ('wrong', 'wrong'),
    "TOOLSCENE/eraser-cut-undo": (7.58, 7.55),
    "TOOLSCENE/eraser-erase": ('wrong', 'wrong'),
    "TOOLSCENE/eraser-erase-undo": (4.67, 4.62),
    "TOOLSCENE/fill-tap": ('never', 'never'),
    "TOOLSCENE/fill-undo": (0.78, 0.70),
    "TOOLSCENE/select-rectangle": (2.72, 2.71),
    "TOOLSCENE/move-lift": ('refused', 'refused'),
    "TOOLSCENE/move-drag": ('refused', 'refused'),
    "TOOLSCENE/move-done": ('refused', 'refused'),
    "TOOLSCENE/move-undo": ('refused', 'refused'),
    "TOOLSCENE/liquify-drag": ('never', 'wrong'),
    "TOOLSCENE/liquify-undo": (0.83, 0.92),
    "TOOLSCENE/tool-liquify-to-brush": (0.75, 0.84),
    "TOOLSCENE/other-layer-stroke": ('never', 4.94),
    "TOOLSCENE/other-layer-undo": (1.00, 7.86),
    "TOOLSCENE/frame-next": (8.15, 18.31),
    "TOOLSCENE/frame-previous": (2.88, 'wrong'),
    "TOOLSCENE/scrub-two-frames": (23.09, 17.45),
    "TOOLSCENE/pan": (2.38, 1.84),
    "TOOLSCENE/pan-back": (1.91, 1.66),
    "TOOLSCENE/zoom-in": (1.65, 1.50),
    "TOOLSCENE/zoom-out": (1.74, 1.51),
    "HIDESCENE/select-other": (6.17, 3.28),
    "HIDESCENE/select-active": (0.59, 0.34),
    "HIDESCENE/hide-layer": ('wrong', 'never'),
    "HIDESCENE/show-layer": (0.32, 0.31),
    "HIDESCENE/hide-grade": ('wrong', 'wrong'),
    "HIDESCENE/undo-hide": (1.06, 0.53),
    "HIDESCENE/redo-hide": ('wrong', 'wrong'),
    "HIDESCENE/show-grade": (0.41, 0.35),
    "HIDESCENE/opacity-down": ('never', 'never'),
    "HIDESCENE/opacity-up": (0.35, 0.38),
    "HIDESCENE/blend-multiply": ('wrong', 'wrong'),
    "HIDESCENE/blend-normal": ('never', 'wrong'),
    "HIDESCENE/effect-off": ('wrong', 'wrong'),
    "HIDESCENE/effect-on-undo": ('wrong', 'wrong'),
    "HIDESCENE/reorder": ('never', 'never'),
    "HIDESCENE/reorder-undo": ('never', 0.86),
}

# The two successful runs used this fixture. Check before spending any iPad time.
REFERENCE = "2a1909705c612947d161f279eae2a2be20c94523"
ORDER = ("main-1", "base-1", "main-2", "base-2")
TAGS = ("TOOLSCENE", "HIDESCENE")


def check_fixture(root, commit):
    git = ["git", "-C", root]
    paths = ["PaintSoftware/Debug/ToolSceneSeed.swift", "PaintSoftwareUITests/ToolSceneUITestCase.swift",
             "PaintSoftwareUITests/ToolLatencyUITests.swift", "PaintSoftwareUITests/HideSceneUITests.swift"]
    if subprocess.run(git + ["diff", "--quiet", REFERENCE, commit, "--"] + paths).returncode:
        raise ValueError(f"{commit[:8]}: sweep tests or tool scene changed, review the comparison")

    def hide_scene(revision):
        # This source also contains many unrelated test scenes.
        source = subprocess.check_output(git + ["show", revision + ":PaintSoftware/Debug/UITestSeeds.swift"], text=True)
        scene = re.search(r"^    enum HideScene .*?^    static func seedHideSceneIfRequested\(.*?^    \}$",
                          source, re.M | re.S)
        if not scene:
            raise ValueError(f"{revision[:8]}: cannot identify the HideScene fixture")
        return scene[0]

    if hide_scene(commit) != hide_scene(REFERENCE):
        raise ValueError(f"{commit[:8]}: HideScene changed, review the comparison")


def baseline(root, candidate):
    state = Path.home() / ".config/paintapp/resign_state"
    commits = re.findall(r"^LAST_SOURCE_SHA=([0-9a-f]{40})$", state.read_text(), re.M)
    if len(commits) != 1:
        raise ValueError(f"need the installed source in {state}")
    installed = commits[0]
    check_fixture(root, installed)
    check_fixture(root, candidate)
    return installed


def timings(tables, commit):
    values = {}
    for tag in TAGS:
        if tag not in tables:
            raise ValueError(f"missing {tag}.csv")
        data = io.StringIO(tables[tag])
        if data.readline().strip() != f"# {tag} build: {commit[:8]}":
            raise ValueError(f"{tag}.csv does not name {commit[:8]}")
        for row in csv.DictReader(data):
            step = f"{tag}/{row['step']}"
            if step in values:
                raise ValueError(f"duplicate {step}")
            if row["result"] != "ok" or row["wrong"] != "0":
                raise ValueError(f"{step}: {row['result']}, {row['wrong']} wrong readings")
            act, shown, total = (float(row[k]) for k in ("act_s", "shown_s", "total_s"))
            # The three times are rounded independently to hundredths.
            if not (0 <= act <= total < math.inf and 0 <= shown <= total and
                    total > 0 and abs(act + shown - total) < 0.015):
                raise ValueError(f"{step}: invalid timing")
            values[step] = total
    if values.keys() != HISTORY.keys():
        raise ValueError(f"missing {sorted(HISTORY.keys() - values.keys())}, extra {sorted(values.keys() - HISTORY.keys())}")
    return values


def compare(runs, installed):
    report = [f"Touch to correct picture (s) | candidate | installed {installed[:8]} | historical 5e5bf15a"]
    slower = []
    comparable = 0
    for step, old in HISTORY.items():
        a, b, c, d = (runs[name][step] for name in ORDER)
        samples = (a, c)
        refs = [(installed[:8], (b, d))]
        if all(isinstance(value, float) for value in old):
            refs.append(("historical 5e5bf15a", old))
            comparable += 1
        for label, pair in refs:
            # Match the CSV precision. For example, 0.56 - 0.31 must pass a 0.25 s bound.
            bound = round(max(abs(a - c), abs(pair[0] - pair[1]), 0.25), 2)
            if all(round(t - ref, 2) > bound for t, ref in zip(samples, pair)):
                slower.append(f"{step} SLOWER than {label} in both pairs (bound {bound:.2f} s)")
        report.append(f"{step} | {a:.2f}/{c:.2f} | {b:.2f}/{d:.2f} | {old[0]}/{old[1]}")
    report.append(f"Comparable pairs: installed {len(HISTORY)}/{len(HISTORY)}, pre-scheduler {comparable}/{len(HISTORY)}")
    return report, slower


if __name__ == "__main__":
    try:
        print(baseline(str(Path(__file__).resolve().parents[1]), "HEAD"))
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"ship-sweep: {error}")
