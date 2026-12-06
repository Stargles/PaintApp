#!/usr/bin/env python3
"""The media seam (FILM_AND_SOUND.md §5).

1. Only PaintSoftware/Platform/ may import a media framework (AVFoundation, AVFAudio, AVKit, AudioToolbox,
   CoreAudio, CoreMedia, VideoToolbox) — except the files in ALLOWLIST, which imported one before the seam
   existed and move behind it (`AppleSoundDecoder`, `AppleMovieWriter`, F2). The list only shrinks: a file
   that no longer needs its entry is reported, so the entry is deleted with the change that freed it.
2. The sound core, PaintSoftware/Engine/Audio/ and PaintSoftware/Engine/Media/, imports nothing but
   Foundation and Synchronization and spells no queue or thread: it carries to another platform as is.

Exit 0 when clean. Run from anywhere.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "PaintSoftware"
SEAM = APP / "Platform"
CORE = [APP / "Engine/Audio", APP / "Engine/Media"]
MEDIA = re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:\w+\s+)?(AVFoundation|AVFAudio|AVKit|AudioToolbox|CoreAudio|CoreMedia|VideoToolbox)\b")
IMPORT = re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:\w+\s+)?(\w+)")
CORE_IMPORTS = {"Foundation", "Synchronization"}
CORE_FORBIDDEN = re.compile(r"\b(DispatchQueue|DispatchSemaphore|Thread|NSLock|NSCondition|os_unfair_lock)\b")
ALLOWLIST = set((ROOT / "tools/media-seam-allowlist.txt").read_text().split())

problems = []
importers = set()
for path in sorted(APP.rglob("*.swift")):
    relative = str(path.relative_to(ROOT))
    if any(MEDIA.match(line) for line in path.read_text().splitlines()):
        importers.add(relative)
    if SEAM in path.parents:
        continue
    if any(core in path.parents for core in CORE):
        for number, line in enumerate(path.read_text().splitlines(), 1):
            code = line.split("//", 1)[0]
            imported = IMPORT.match(code)
            if imported and imported.group(1) not in CORE_IMPORTS:
                problems.append(f"{relative}:{number}: the sound core imports only {sorted(CORE_IMPORTS)}: {line.strip()}")
            if CORE_FORBIDDEN.search(code):
                problems.append(f"{relative}:{number}: the sound core spells no queue, thread or lock: {line.strip()}")
outside = {f for f in importers if not f.startswith(str(SEAM.relative_to(ROOT)) + "/")}
for relative in sorted(outside - ALLOWLIST):
    problems.append(f"{relative}: imports a media framework outside Platform/ — put the call behind SoundOutput, SoundDecoder or MovieWriter")
for relative in sorted(ALLOWLIST - outside):
    problems.append(f"{relative}: no longer needs its allowlist entry — delete it from tools/media-seam-allowlist.txt")

print("\n".join(problems) if problems else f"media seam: clean ({len(ALLOWLIST)} files still to move behind it)")
sys.exit(1 if problems else 0)
