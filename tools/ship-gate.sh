#!/bin/bash
# **The ship bar (owner, Dec 8): no build reaches the iPad unless its evidence is all green, for that exact sha.**
#
#   tools/ship-gate.sh <sha>          # exit 0 "ship-gate: GREEN", 1 with one line per missing or red piece, 64 usage
#
# Reads ~/PaintWork/ship-<sha, 8 characters>/ (SHIP_DIR overrides), filled by the scripts that ran each piece with
# SHIP_EVIDENCE=<name> (tools/ship-evidence.sh writes the `.meta` beside each result: the tree's sha and whether it
# was clean, configuration, destination, exit code). Every count is read again here from the xcresult, never from
# the meta. The pieces (TODO's ship bar, docs/DEVICE.md "The ship gate"):
#
# Where each piece runs (owner, Dec 9): (a) and (e) on an iPad (9th generation) simulator (tools/sim-ship-test.sh — the
# suite's test hooks are simulator-only and its tests read the Mac's repo), (c) and (d) on the iPad, (b) on its own
# simulator. The xcresult's own device is checked, not only the meta.
#
#  (a) full-ui      the full UI suite on an iPad 9 simulator held landscape, in Release (`tools/sim-ship-test.sh <udid> full`):
#                   executed = the sha's static `func test` count less the
#                   declared skips (tools/ship-skips.txt at the sha: the tests that touch the owner's Photos; none of
#                   them may appear in the run, and nothing else may be missing), 0 failed — except a test listed in
#                   known-reds.txt with a BUGS.md reference that BUGS.md at the sha holds.
#  (b) playcheck    tools/playcheck.sh green (its own simulator; the install gate of docs/DEVICE.md).
#  (c) firstfive    FirstFiveMinutesUITests on the iPad in Release: 1 test, passed; its FIRSTFIVE.csv names this
#                   build and every step shows the right picture within its bound. No known reds here.
#  (d) sweep/{main,base}-{1,2}   the timed sweep (ToolLatencyUITests, HideSceneUITests) on the iPad in Release,
#                   interleaved A/B/A/B against 5e5bf15a (a tree of it plus only the tests' graft, committed). A row
#                   is slower when BOTH pairs agree: main − base > max(main's spread, base's spread, the floor) in
#                   each pair — the two-pair rule of docs/TESTING.md; floor SHIP_SWEEP_FLOOR (0.25 s, one screen
#                   reading on the iPad, INFERRED). The bar is the touch to the CORRECT picture, so a base row whose
#                   result is `wrong`, `never` or `refused` (the base refused the tool for memory) never got there:
#                   it counts as never correct and main cannot be slower on it (orchestrator rulings 1–2, Dec 9).
#                   A base table must hold every row main timed (a refused tool is a `refused` row, not a gap).
#                   A wrong, never-shown or refused row on main is a regression unless the base shows the same in
#                   both pairs and known-reds.txt lists it (`TOOLSCENE/fill-tap BUGS.md: <heading words>`).
#  (f) timed-ipad    UndoAtRest and LiquifyCadence on the iPad in Release, with the same known-red rule as (a).
#  (e) fast-debug, fast-release   the fast tier on an iPad 9 simulator (`tools/sim-ship-test.sh <udid> fast`,
#                   CONFIG=Debug and Release):
#                   executed = static, 0 failed (known reds as in (a)).
#
# known-reds.txt: one `<test id or TAG/step> BUGS.md: <words of the entry's heading>` a line; `#` comments.
#
# Evidence made on an earlier commit holds for <sha> when only the harness moved (orchestrator ruling 4, Dec 9): an
# ancestor on <sha>'s first-parent line with `git diff --quiet <ancestor> <sha> -- PaintSoftware/` (the app's sources
# unchanged). Every such ancestor's folder ~/PaintWork/ship-<ancestor8>/ is read, nearest first (SHIP_DIR before
# them); a piece is taken from the nearest folder that holds it, and known-reds.txt lines from all of them. Any
# change under PaintSoftware/ ends the line. Only (a) can bridge a reviewed fix with a full-ui + ui-rerun pair.
# bash 3.2; python3 (system).
set -u -o pipefail
ROOT=${SHIP_REPO:-$(cd "$(dirname "$0")/.." && pwd)}   # SHIP_REPO: the repo, for the copy install.sh pins
[ $# -eq 1 ] || { echo "usage: tools/ship-gate.sh <sha>" >&2; exit 64; }
SHA=$(git -C "$ROOT" rev-parse --verify -q "$1^{commit}") || { echo "ship-gate: REFUSE — $1 is not a commit here" >&2; exit 64; }
DIR=${SHIP_DIR:-}
BASE=$(git -C "$ROOT" rev-parse --verify -q "${SHIP_BASE:-5e5bf15a}^{commit}") \
    || { echo "ship-gate: REFUSE — the base ${SHIP_BASE:-5e5bf15a} is not a commit here" >&2; exit 64; }
SELECTOR=$(cd "$(dirname "$0")" && pwd)/ship-test-selection.py
exec python3 - "$SELECTOR" "$ROOT" "$SHA" "$DIR" "$BASE" "${SHIP_SWEEP_FLOOR:-0.25}" <<'EOF'
import csv, io, json, os, re, runpy, shutil, subprocess, sys, tarfile, tempfile
from pathlib import Path

selector_path, root, sha, ship_dir, base, floor = sys.argv[1:]
floor = float(floor)
problems = []
notes = []

def refuse(piece, text):
    problems.append("ship-gate: %s %s" % (piece, text))

def git(*args):
    return subprocess.run(["git", "-C", root] + list(args), capture_output=True, text=True)

def at_sha(path, commit=sha):
    out = git("show", "%s:%s" % (commit, path))
    return out.stdout if out.returncode == 0 else None

# Ruling 4: the commits whose evidence holds for the sha — it and its first-parent ancestors back to the first one
# whose app sources (PaintSoftware/) differ.
same_app = [sha]
for commit in git("rev-list", "--first-parent", "--max-count=500", sha).stdout.split()[1:]:
    if git("diff", "--quiet", commit, sha, "--", "PaintSoftware/").returncode != 0:
        break
    same_app.append(commit)
folders = ([ship_dir] if ship_dir else []) + [os.path.expanduser("~/PaintWork/ship-%s" % c[:8]) for c in same_app]
folders = [f for i, f in enumerate(folders) if os.path.isdir(f) and f not in folders[:i]]
folder = folders[0] if folders else (ship_dir or os.path.expanduser("~/PaintWork/ship-%s" % sha[:8]))

ui_dirs = {}

def where(name):
    """The nearest folder holding `name`'s meta (the sha's own first)."""
    if name in ui_dirs:
        return ui_dirs[name]
    for f in folders:
        if os.path.isfile(os.path.join(f, name + ".meta")):
            return f
    return folder

# Older shas retain the evidence contract that was in force when they shipped.
groups = {}
skips_for_plan = set()

def inventory(commit):
    archive = subprocess.check_output(["git", "-C", root, "archive", commit, "PaintSoftwareUITests", "tools/ship-skips.txt"])
    with tarfile.open(fileobj=io.BytesIO(archive)) as files:
        sources = ((file.name, files.extractfile(file).read().decode()) for file in files
                   if file.isfile() and file.name.endswith(".swift"))
        return selector["selection"](sources, files.extractfile("tools/ship-skips.txt").read().decode())

if at_sha("tools/ship-test-selection.py") is not None:
    try:
        selector = runpy.run_path(selector_path)
        groups, skips_for_plan = inventory(sha)
    except (OSError, ValueError, subprocess.CalledProcessError, tarfile.TarError) as error:
        sys.exit(f"ship-gate: REFUSE — cannot read test selection: {error}")

def static_count(pattern):
    """`func test` declarations in the sha's PaintSoftwareUITests files whose names match `pattern`."""
    names = git("ls-tree", "--name-only", sha, "PaintSoftwareUITests/").stdout.split()
    count = 0
    for name in names:
        if name.endswith(".swift") and re.search(pattern, os.path.basename(name)):
            count += len(re.findall(r"^\s*(?:@\w+\s+)*(?:override\s+)?func\s+test[A-Za-z0-9_]*\(\)", at_sha(name) or "", re.M))
    return count

def meta(name):
    path = os.path.join(where(name), name + ".meta")
    if not os.path.isfile(path):
        return None
    return dict(line.rstrip("\n").split("=", 1) for line in open(path) if "=" in line)

def summary(name):
    path = os.path.join(where(name), name + ".xcresult")
    if not os.path.isdir(path):
        return None
    out = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", path],
                         capture_output=True, text=True)
    try:
        return json.loads(out.stdout)
    except ValueError:
        return None

def attachments(name, wanted):
    """The text of each attachment of the xcresult whose name starts with one of `wanted`."""
    path = os.path.join(where(name), name + ".xcresult")
    out_dir = tempfile.mkdtemp(prefix="ship-gate-")
    try:
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", path, "--output-path", out_dir],
                       capture_output=True, text=True)
        found = {}
        manifest = os.path.join(out_dir, "manifest.json")
        for test in (json.load(open(manifest)) if os.path.isfile(manifest) else []):
            for a in test.get("attachments", []):
                label = a.get("suggestedHumanReadableName", "")
                for tag in wanted:
                    # Xcode files `<tag>.csv` as `<tag>_<n>_<UUID>.csv` (Xcode 26.6, MEASURED Dec 8).
                    if re.match(re.escape(tag) + r"(_\d+_[0-9A-Fa-f-]+)?\.csv$", label):
                        found[tag] = open(os.path.join(out_dir, a["exportedFileName"])).read()
        return found
    finally:
        shutil.rmtree(out_dir, ignore_errors=True)

bugs = at_sha("BUGS.md") or ""
headings = [line for line in bugs.splitlines() if line.startswith("#")]
known = {}
for known_path in [os.path.join(f, "known-reds.txt") for f in folders]:
    if not os.path.isfile(known_path):
        continue
    for number, line in enumerate(open(known_path), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"(\S+)\s+BUGS\.md:\s*(.+)$", line)
        if not m:
            refuse("known-reds", "%s line %d has no `BUGS.md: <heading words>` reference: %s" % (known_path, number, line))
            continue
        if not any(m.group(2).strip() in h for h in headings):
            refuse("known-reds", "%s line %d cites a BUGS.md entry the sha's BUGS.md does not hold: %s" % (known_path, number, line))
            continue
        known[m.group(1)] = m.group(2).strip()

IPAD9 = "iPad (9th generation)"
FAST_FILES = r"(LogicTests|CharacterizationTests)\.swift$|^PerfBaselineTests\.swift$"   # (e), the fast tier
UI_FILES = r"^(?!.*(LogicTests|CharacterizationTests)\.swift$)(?!PerfBaselineTests\.swift$).*\.swift$"   # (a), the rest

def made_by(piece, name, config, on_ipad, commit=sha, on_ipad9_sim=False):
    """The meta exists, names the commit, a clean tree, the configuration and the destination."""
    m = meta(name)
    if m is None:
        refuse(piece, "MISSING: %s.meta and %s.xcresult — run it with SHIP_EVIDENCE=%s" % (name, name, name))
        return None
    ok = True
    if commit is not None and m.get("sha") not in (same_app if commit == sha else [commit]):
        refuse(piece, "%s ran on %s, not %s or an ancestor with the same app sources" % (name, m.get("sha", "?")[:8], commit[:8]))
        ok = False
    elif commit is not None and m.get("sha") != commit:
        notes.append("ship-gate: %s ran on %s — the app sources (PaintSoftware/) are %s's, so it holds"
                     % (name, m.get("sha", "?")[:8], commit[:8]))
    if m.get("dirty") != "0":
        refuse(piece, "%s ran on a tree with uncommitted changes" % name); ok = False
    if config and m.get("config") != config:
        refuse(piece, "%s ran in %s, not %s" % (name, m.get("config"), config)); ok = False
    if on_ipad and not m.get("dest", "").startswith("ipad:"):
        refuse(piece, "%s ran on %s, not the iPad" % (name, m.get("dest"))); ok = False
    if on_ipad9_sim and not m.get("dest", "").startswith("simulator:"):
        refuse(piece, "%s ran on %s, not an iPad 9 simulator" % (name, m.get("dest"))); ok = False
    return m if ok else None

def executed(name):
    """The `Class/test` ids the xcresult ran."""
    out = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path",
                          os.path.join(where(name), name + ".xcresult")], capture_output=True, text=True)
    ids = set()
    def walk(node):
        if node.get("nodeType") == "Test Case":
            ids.add(re.sub(r"\(\)$", "", node.get("nodeIdentifier", "")))
        for child in node.get("children", []):
            walk(child)
    try:
        for node in json.loads(out.stdout).get("testNodes", []):
            walk(node)
    except ValueError:
        pass
    return ids

def declared_skips():
    """tools/ship-skips.txt at the sha: `Class/test` → reason. Each must name a test the sha declares."""
    skips = {}
    for number, line in enumerate((at_sha("tools/ship-skips.txt") or "").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        test, _, reason = line.partition(" ")
        cls, _, method = test.partition("/")
        declared = False
        for path in git("ls-tree", "--name-only", sha, "PaintSoftwareUITests/").stdout.split():
            text = at_sha(path) or ""
            if re.search(r"class\s+%s\b" % re.escape(cls), text) and re.search(r"func\s+%s\(" % re.escape(method), text):
                declared = True
        if not method or not reason.strip() or not declared:
            refuse("(a)", "tools/ship-skips.txt line %d is not `<Class>/<test that exists> <reason>`: %s" % (number, line))
            continue
        skips[test] = reason.strip()
    return skips

def match_tests(piece, name, expected):
    ran = executed(name)
    missing, extra = expected - ran, ran - expected
    if missing:
        refuse(piece, "%s missing tests: %s" % (name, ", ".join(sorted(missing))))
    if extra:
        refuse(piece, "%s selected extra tests: %s" % (name, ", ".join(sorted(extra))))
    return not (missing or extra)

def counted(piece, name, static, on_ipad, known_ok=True, on_ipad9_sim=False,
            group=None, require_run=False, repairing=None):
    """The xcresult ran every static test, and none failed but a known red."""
    s = summary(name)
    if s is None:
        refuse(piece, "MISSING or unreadable: %s.xcresult" % name)
        return False
    ok = True
    if on_ipad:
        platforms = {d.get("device", {}).get("platform") for d in s.get("devicesAndConfigurations", [])}
        if platforms != {"iOS"}:
            refuse(piece, "%s.xcresult ran on %s, not a device" % (name, sorted(p or "?" for p in platforms))); ok = False
    if on_ipad9_sim:
        devices = {(d.get("device", {}).get("platform"), d.get("device", {}).get("modelName"))
                   for d in s.get("devicesAndConfigurations", [])}
        if devices != {("iOS Simulator", IPAD9)}:
            refuse(piece, "%s.xcresult ran on %s, not an %s simulator" % (name, sorted(devices), IPAD9)); ok = False
    if groups and group is not None:
        expected = groups[group] - skips_for_plan
        static = len(expected)
        ok = match_tests(piece, name, expected) and ok
    if require_run and s.get("skippedTests"):
        refuse(piece, "%s skipped %s selected tests" % (name, s["skippedTests"])); ok = False
    total = s.get("totalTestCount")
    if total != static:
        refuse(piece, "%s executed %s tests, static count %d" % (name, total, static)); ok = False
    if repairing is not None:
        failures = {re.sub(r"\(\)$", "", f.get("testIdentifierString", "")) for f in s.get("testFailures", [])}
        if (s.get("result") != "Failed" or not failures or not failures <= expected
                or len(failures) != s.get("failedTests")
                or s.get("passedTests") != static - len(failures) - s.get("skippedTests", 0)
                or {t.split("/")[0] for t in failures} != repairing):
            refuse(piece, "full-ui failures do not match the reviewed classes")
            return False
        return ok
    if group == "rerun" and (s.get("passedTests") != static or s.get("failedTests") != 0 or s.get("result") != "Passed"):
        refuse(piece, "ui-rerun must pass every selected test")
        ok = False
    for f in s.get("testFailures", []):
        test = f.get("testIdentifierString", "?")
        if known_ok and test in known:
            continue
        text = (f.get("failureText") or "").strip().splitlines()
        refuse(piece, "%s RED %s: %s" % (name, test, text[0][:160] if text else ""))
        ok = False
    if s.get("failedTests", 0) and not s.get("testFailures"):
        refuse(piece, "%s reports %s failed with no failure listed" % (name, s.get("failedTests"))); ok = False
    return ok

def table(text):
    rows = [line for line in text.splitlines() if not line.startswith("#")]
    return {r["step"]: r for r in csv.DictReader(io.StringIO("\n".join(rows)))}

def seconds(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return float("inf")

def outcome(row):
    """`ok`, `wrong`, `never` or `refused` — from the result column, or from the readings on an older table."""
    result = row.get("result") or ""
    if result in ("ok", "wrong", "never", "refused"):
        return result
    return "wrong" if int(row.get("wrong") or 0) else ("never" if seconds(row.get("total_s")) == float("inf") else "ok")

def to_correct(row):
    """Seconds from the touch to the correct picture; never (inf) for a row that did not reach it."""
    return seconds(row["total_s"]) if outcome(row) == "ok" else float("inf")

# (a) The full UI suite, less the declared skips (ruling 3), on an iPad 9 simulator held landscape (owner, Dec 9:
# 1080 × 810, the way he holds the iPad; PaintUITestCase.suiteOrientation reads PAINT_TEST_ORIENTATION).
def check_rerun(plan):
    original, failed, rerun, newer = selector["rerun_plan"](plan, root, sha, groups, skips_for_plan)
    home = Path.home() / "PaintWork"
    if any((home / f"ship-{c[:8]}" / "full-ui.meta").exists() for c in newer):
        raise ValueError("use the latest full-ui")
    # Scope this exception to (a) only. No other evidence comes from the failed build's folder.
    ui_dirs["full-ui"] = ship_dir or home / f"ship-{original[:8]}"
    ui_dirs["ui-rerun"] = plan.parent
    full = made_by("(a)", "full-ui", "Release", False, commit=original, on_ipad9_sim=True)
    fix = made_by("(a)", "ui-rerun", "Release", False, on_ipad9_sim=True)
    if not full or not fix:
        return
    if full["sha"] != original or fix["sha"] != sha or not all(
            m["dest"].endswith(":landscape") for m in (full, fix)):
        raise ValueError("full-ui and ui-rerun must match the reviewed SHAs and run in landscape")
    digest = git("hash-object", str(plan)).stdout.strip()
    if not digest or fix.get("selectors", "").split()[:2] != ["rerun", digest]:
        raise ValueError("ui-rerun was not run with this reviewed plan")
    if fix.get("rc") != "0" or not 0 < int(full.get("finished", 0)) < int(fix.get("finished", 0)):
        raise ValueError("need a successful ui-rerun after full-ui")
    before, skips = inventory(original)
    if any(before[k] != groups[k] for k in before if k != "full"):
        raise ValueError("a separate test tier changed, need fresh full-ui")
    if skips != skips_for_plan or before["full"] - groups["full"] or groups["full"] - before["full"] - rerun:
        raise ValueError("UI tests removed, newly uncovered or exclusions changed")
    groups.update(original=before["full"], rerun=rerun)
    counted("(a)", "full-ui", None, False, on_ipad9_sim=True, group="original", repairing=failed)
    counted("(a)", "ui-rerun", None, False, known_ok=False, on_ipad9_sim=True, group="rerun", require_run=True)
    notes.append(f"ship-gate: full-ui {original[:8]}, reviewed rerun on {sha[:8]} ({len(rerun - skips)} tests)")

plan = Path(ship_dir or Path.home() / "PaintWork" / f"ship-{sha[:8]}") / "ui-rerun.txt"
if groups and (plan.exists() or plan.with_suffix(".meta").exists()):
    try:
        check_rerun(plan)
    except (ValueError, OSError, subprocess.CalledProcessError, tarfile.TarError) as error:
        refuse("(a)", f"ui-rerun: {error}")
else:
    m = made_by("(a)", "full-ui", "Release", False, on_ipad9_sim=True)
    if m and not m.get("dest", "").endswith(":landscape"):
        refuse("(a)", "full-ui ran on %s, not landscape — run it with PAINT_TEST_ORIENTATION=landscape" % m.get("dest"))
    elif m and groups:
        if git("diff", "--quiet", m["sha"], sha, "--", "PaintSoftwareUITests", "PaintSoftware.xcodeproj",
               "PaintSoftware-Info.plist", "tools/ship-skips.txt", "tools/ship-test-selection.py").returncode:
            refuse("(a)", "full-ui predates test or project changes — need reviewed rerun or fresh full-ui")
        counted("(a)", "full-ui", None, False, on_ipad9_sim=True, group="full")
    elif m:
        skips = declared_skips()
        ran_skipped = sorted(set(skips) & executed("full-ui"))
        if ran_skipped:
            refuse("(a)", "full-ui ran tests the iPad must never run (tools/ship-skips.txt): %s" % " ".join(ran_skipped))
        counted("(a)", "full-ui", static_count(UI_FILES) - len(skips), False, on_ipad9_sim=True)

# (b) Playcheck.
m = made_by("(b)", "playcheck", None, False)
if m:
    if m.get("rc") != "0":
        refuse("(b)", "playcheck exited %s" % m.get("rc"))
    counted("(b)", "playcheck", 1, False, known_ok=False, group="playcheck",
            on_ipad9_sim=bool(groups), require_run=bool(groups))

# (c) The owner's first five minutes.
if made_by("(c)", "firstfive", "Release", True):
    firstfive_count = None if groups else static_count(r"^FirstFiveMinutesUITests\.swift$")
    if counted("(c)", "firstfive", firstfive_count, True, known_ok=False, group="firstfive", require_run=bool(groups)):
        text = attachments("firstfive", ["FIRSTFIVE"]).get("FIRSTFIVE")
        if text is None:
            refuse("(c)", "firstfive.xcresult holds no FIRSTFIVE.csv")
        else:
            open(os.path.join(where("firstfive"), "firstfive.csv"), "w").write(text)
            first = text.splitlines()[0] if text else ""
            # The bundle's stamp when it has one (the meta already names the clean sha that ran it).
            stamp = first.strip().replace("# FIRSTFIVE build: ", "")
            if stamp not in [c[:8] for c in same_app] + ["unknown"]:
                refuse("(c)", "FIRSTFIVE.csv was not built from a clean %s or an ancestor with its app sources: %s"
                       % (sha[:8], first))
            rows = table(text)
            if not rows:
                refuse("(c)", "FIRSTFIVE.csv has no steps")
            for step, r in rows.items():
                if r.get("result") != "ok" or seconds(r.get("total_s")) > seconds(r.get("bound_s")):
                    refuse("(c)", "firstfive %s: %s (touch to picture %s s, bound %s s)"
                           % (step, r.get("result"), r.get("total_s"), r.get("bound_s")))

# (d) The timed sweep against the pre-scheduler base, two interleaved pairs.
runs = {}
for role in ("main", "base"):
    for n in (1, 2):
        name = "sweep/%s-%d" % (role, n)
        m = made_by("(d)", name, "Release", True, commit=sha if role == "main" else None)
        if m is None:
            continue
        if role == "base":
            other = m.get("sha", "")
            if git("merge-base", "--is-ancestor", base, other).returncode != 0:
                refuse("(d)", "%s ran on %s, which is not %s plus a graft" % (name, other[:8], base[:8])); continue
            changed = git("diff", "--name-only", base, other).stdout.split()
            app = [p for p in changed if p.startswith("PaintSoftware/") and not p.startswith("PaintSoftware/Debug/")
                   and p != "PaintSoftware/Views/CanvasSizePickerView.swift"]
            if app:
                refuse("(d)", "%s's tree changes %s's app beyond the seed: %s" % (name, base[:8], " ".join(app[:5]))); continue
        s = summary(name)
        if s is None:
            refuse("(d)", "MISSING or unreadable: %s.xcresult" % name); continue
        if groups:
            if {d.get("device", {}).get("platform") for d in s.get("devicesAndConfigurations", [])} != {"iOS"}:
                refuse("(d)", f"{name}.xcresult did not run on the iPad")
            match_tests("(d)", name, groups["sweep"])
            if s.get("totalTestCount") != len(groups["sweep"]) or s.get("skippedTests"):
                refuse("(d)", f"{name}.xcresult must run each sweep test once")
        tables = attachments(name, ["TOOLSCENE", "HIDESCENE"])
        if "TOOLSCENE" not in tables:
            refuse("(d)", "%s.xcresult holds no TOOLSCENE.csv (ToolLatencyUITests did not finish)" % name)
        if "HIDESCENE" not in tables:
            refuse("(d)", "%s.xcresult holds no HIDESCENE.csv (HideSceneUITests did not finish)" % name)
        runs[(role, n)] = (int(m.get("finished", "0")), {tag: table(text) for tag, text in tables.items()})
if len(runs) == 4:
    order = [role for (role, n), _ in sorted(runs.items(), key=lambda item: item[1][0])]
    if any(order[i] == order[i + 1] for i in range(3)):
        refuse("(d)", "the four runs were not interleaved A/B/A/B: %s" % " ".join(order))
    for tag in ("TOOLSCENE", "HIDESCENE"):
        tables = {key: runs[key][1].get(tag) for key in runs}
        if any(t is None for t in tables.values()):
            continue
        steps = []
        for key in (("main", 1), ("main", 2), ("base", 1), ("base", 2)):
            steps += [step for step in tables[key] if step not in steps]
        for step in steps:
            m1, m2 = tables[("main", 1)].get(step), tables[("main", 2)].get(step)
            b1, b2 = tables[("base", 1)].get(step), tables[("base", 2)].get(step)
            if m1 is None or m2 is None:
                refuse("(d)", "%s/%s: the base timed it, main did not (main-1 %s, main-2 %s)"
                       % (tag, step, "yes" if m1 else "no", "yes" if m2 else "no")); continue
            if b1 is None or b2 is None:
                refuse("(d)", "%s/%s: main timed it, the base did not (base-1 %s, base-2 %s) — a refused tool is a "
                       "`refused` row" % (tag, step, "yes" if b1 else "no", "yes" if b2 else "no")); continue
            mt = [to_correct(r) for r in (m1, m2)]
            bt = [to_correct(r) for r in (b1, b2)]
            spread = lambda pair: abs(pair[0] - pair[1]) if all(v != float("inf") for v in pair) else 0.0
            bound = max(spread(mt), spread(bt), floor)
            if all(mt[i] != float("inf") and mt[i] - bt[i] > bound for i in (0, 1)):
                refuse("(d)", "%s/%s SLOWER than %s in both pairs: main %s vs base %s s (bound %.2f s)"
                       % (tag, step, base[:8], "/".join("%.2f" % v for v in mt), "/".join("%.2f" % v for v in bt), bound))
            main_bad = [outcome(r) for r in (m1, m2) if outcome(r) != "ok"]
            base_bad = all(outcome(r) != "ok" for r in (b1, b2))
            if main_bad and not (base_bad and "%s/%s" % (tag, step) in known):
                refuse("(d)", "%s/%s on main: %s (%s and %s wrong readings)%s"
                       % (tag, step, "/".join(main_bad), m1.get("wrong"), m2.get("wrong"),
                          "" if base_bad else "; the base reaches the right picture — a regression"))

# (e) The fast tier, Debug and Release.
fast = None if groups else static_count(FAST_FILES)
for config in ("Debug", "Release"):
    name = "fast-%s" % config.lower()
    if made_by("(e)", name, config, False, on_ipad9_sim=True):
        counted("(e)", name, fast, False, on_ipad9_sim=True, group="fast")

# (f) The timing tests that used to run with the parallel simulator suite.
if groups and made_by("(f)", "timed-ipad", "Release", True):
    counted("(f)", "timed-ipad", None, True, group="timed-ipad", require_run=True)

for line in notes + problems:
    print(line)
if problems:
    print("ship-gate: REFUSED %s — %d problem(s); evidence folder %s" % (sha[:8], len(problems), folder))
    sys.exit(1)
print("ship-gate: GREEN %s — evidence in %s" % (sha[:8], folder))
EOF
