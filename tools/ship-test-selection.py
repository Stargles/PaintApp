#!/usr/bin/env python3
"""Partition the XCTest bundle once for the runner and the ship gate."""

import json
import re
import subprocess
import sys
from pathlib import Path

TARGET = "PaintSoftwareUITests"
DEVICE = {
    "firstfive": {"FirstFiveMinutesUITests"},
    "sweep": {"ToolLatencyUITests", "HideSceneUITests"},
    "timed-ipad": {"UndoAtRestUITests", "LiquifyCadenceUITests"},
}
PLAYCHECK = {"PlaycheckGateUITests"}
FAST = re.compile(r"(?:LogicTests|CharacterizationTests)$|^PerfBaselineTests$")
DECLARATION = re.compile(r"^(?:(?:final|private|internal|public) )*(?:class|extension) (\w+)\b")
METHOD = re.compile(r"^\s*(?:@\w+\s+)*(?:override\s+)?func\s+(test\w*)\(\)")


def selection(sources, skip_text):
    """Read class and method names from top-level Swift test classes."""
    groups = {name: set() for name in ("full", "fast", "bench", "playcheck", *DEVICE)}
    reserved = {cls: name for name, classes in DEVICE.items() for cls in classes}
    reserved.update(dict.fromkeys(PLAYCHECK, "playcheck"))
    seen = set()
    for path, source in sources:
        cls = None
        for line in source.splitlines():
            match = DECLARATION.match(line)
            if match:
                cls = match[1]
            elif line.startswith("}"):
                cls = None
            match = METHOD.match(line)
            if not match:
                continue
            if cls is None:
                raise ValueError(f"{path}: cannot resolve class for {match[1]}")
            test = f"{cls}/{match[1]}"
            if test in seen:
                raise ValueError(f"duplicate test {test}")
            seen.add(test)
            group = reserved.get(cls)
            if group is None:
                group = "fast" if FAST.search(cls) else "bench" if cls.endswith("Bench") else "full"
            groups[group].add(test)
    missing = set(reserved) - {test.split("/")[0] for test in seen}
    if missing:
        raise ValueError("missing required test classes: " + ", ".join(sorted(missing)))

    skips = set()
    for line in skip_text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split(maxsplit=1)
        test = parts[0]
        if len(parts) != 2 or test not in groups["full"] or test in skips:
            raise ValueError(f"invalid Photos skip: {line}")
        skips.add(test)
    return groups, skips


def selectors(groups, group, skips):
    selected = groups[group]
    if group == "full":
        excluded = set().union(*(tests for name, tests in groups.items() if name != group))
        classes = {test.split("/")[0] for test in excluded}
        args = [f"-only-testing:{TARGET}", *(f"-skip-testing:{TARGET}/{cls}" for cls in sorted(classes))]
    else:
        classes = {test.split("/")[0] for test in selected}
        args = [f"-only-testing:{TARGET}/{cls}" for cls in sorted(classes)]
    return args + [f"-skip-testing:{TARGET}/{test}" for test in sorted(selected & skips)]


def rerun_plan(path, root, candidate, groups, skips):
    """Review covers the app/helper dependencies. Git and the test declarations set a hard minimum."""
    def git(*args):
        return subprocess.check_output(["git", "-C", root, *args], text=True).strip()

    lines = path.read_text().splitlines()
    if len(lines) < 3 or not lines[1].startswith("reviewed-by ") or not lines[1][12:].strip():
        raise ValueError("ui-rerun.txt needs both SHAs, reviewed-by and failed classes")
    original, target = lines[0].split()
    if target != candidate or not re.fullmatch("[0-9a-f]{40}", original):
        raise ValueError("wrong rerun SHAs")
    history = git("rev-list", "--first-parent", "--max-count=500", candidate).splitlines()
    if original not in history or git("rev-list", "--merges", f"{original}..{candidate}"):
        raise ValueError("full-ui must be on the candidate's direct line without intervening merges")
    available = {t.split("/")[0] for t in groups["full"] - skips}
    coverage = {}
    for line in lines[2:]:
        name, *classes = line.split()
        if name in coverage or not classes or not set(classes) <= available:
            raise ValueError(f"need one row per path with real UI classes: {line}")
        coverage[name] = set(classes)
    failed = coverage.pop("failed", None)
    if not failed:
        raise ValueError("missing failed classes")

    selected = failed.copy()
    for change in git("diff", "--no-renames", "--name-status", original, candidate).splitlines():
        status, name = change.split("\t")
        if name in {"BUGS.md", "TODO.md", "HANDOFF.md", "SESSION_LOG.md"}:
            continue
        if status != "M" or not name.startswith(("PaintSoftware/", TARGET + "/")) or not name.endswith(".swift"):
            raise ValueError(f"need fresh full-ui for {change}")
        covered = coverage.pop(name, None)
        if not covered:
            raise ValueError(f"missing coverage for {name}")
        if name.startswith(TARGET + "/"):
            # Multi-class files and extensions: include every UI class on both sides of the edit.
            for rev in (original, candidate):
                source = git("show", f"{rev}:{name}")
                declared = {m[1] for line in source.splitlines() if (m := DECLARATION.match(line))}
                missing = (declared & available) - covered
                if missing:
                    raise ValueError(f"{name} also needs {sorted(missing)}")
        selected.update(covered)
    if coverage:
        raise ValueError(f"coverage for unchanged paths: {sorted(coverage)}")
    tests = {test for test in groups["full"] if test.split("/")[0] in selected}
    return original, failed, tests, history[:history.index(original)]


def executed(bundle):
    """The `Class/test` ids the xcresult ran."""
    out = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path",
                          bundle], capture_output=True, text=True)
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


def check_playcheck(bundle, expected):
    summary = json.loads(subprocess.check_output(
        ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle]))
    actual = executed(bundle)
    if actual != expected:
        raise ValueError(f"missing {sorted(expected - actual)}, extra {sorted(actual - expected)}")
    if (summary.get("result") != "Passed" or summary.get("failedTests") != 0
            or summary.get("passedTests") != len(expected) or summary.get("totalTestCount") != len(expected)):
        raise ValueError(f"expected all {len(expected)} checks to pass, got {summary.get('passedTests')}")
    print(f"playcheck: {len(expected)} checks passed")


def main():
    group = sys.argv[1]
    root = Path(__file__).resolve().parents[1]
    sources = ((path.name, path.read_text()) for path in sorted((root / TARGET).rglob("*.swift")))
    groups, skips = selection(sources, (root / "tools/ship-skips.txt").read_text())
    if group == "rerun":
        head = subprocess.check_output(["git", "-C", root, "rev-parse", "HEAD"], text=True).strip()
        _, _, groups[group], _ = rerun_plan(Path(sys.argv[2]), root, head, groups, skips)
    tests = groups[group]
    if not tests - skips:
        raise ValueError(f"no tests in {group}")
    if group == "playcheck" and len(sys.argv) > 2 and sys.argv[2]:
        return check_playcheck(sys.argv[2], tests - skips)
    print(len(tests - skips), *selectors(groups, group, skips), sep="\n")


if __name__ == "__main__":
    try:
        main()
    except (IndexError, KeyError, ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"ship-test-selection: {error}")
