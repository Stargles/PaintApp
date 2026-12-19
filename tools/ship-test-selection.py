#!/usr/bin/env python3
"""Partition the XCTest bundle once for the runner and the ship gate."""

import re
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


def main():
    group = sys.argv[1]
    root = Path(__file__).resolve().parents[1]
    sources = ((path.name, path.read_text()) for path in sorted((root / TARGET).rglob("*.swift")))
    groups, skips = selection(sources, (root / "tools/ship-skips.txt").read_text())
    tests = groups[group]
    if not tests - skips:
        raise ValueError(f"no tests in {group}")
    print(len(tests - skips), *selectors(groups, group, skips), sep="\n")


if __name__ == "__main__":
    try:
        main()
    except (IndexError, KeyError, ValueError) as error:
        sys.exit(f"ship-test-selection: {error}")
