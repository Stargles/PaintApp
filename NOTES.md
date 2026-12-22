# dec21-saves worker notes (temporary; deleted in the last commit)

## Goal and done-bar (brief, ~/PaintWork/dec21-lane/WORKER.md + saves brief)
1. No project replaced by an older version because its only fault is the old (v1) recipe format —
   any package, any time (late from iCloud/Files/older build/other device, not downloaded yet).
   Unreadable-now packages are left alone and tried again.
2. "Before app update" copy stays byte-identical to what the old build wrote; new build restores it.
3. Repeated failure never stops launch upkeep; one notice, not one per launch.
4. Whole-or-nothing, kill-safe, links not followed, main never waits, newer formats left alone;
   first launch on 1,000 projects no slower than 242202f1 (counted in a test).
Faults F1-F3: ~/PaintWork/dec21-review/saves.md. Each red on 242202f1 and green after, mutation-checked.

## State
- Worktree ~/PaintWork/PaintApp-dec21-saves, branch tmp/dec21-saves from 242202f1. Evidence ~/PaintWork/dec21-saves.
- Step 1 (this commit): red tests only + a simulator-only launch hook `-simulatePreviousRecipeFormat`.

## Decisions and why
- Read v1 recipes where they are decoded (InterpolationRecipe.init(from:)): v1 = no `correction`
  key (an empty correction); v2 requires it. Every open, check and restore path shares that decoder,
  so a v1 package is never "damaged". Saving writes v2. This replaces the launch conversion, its
  `.drawing-corrections-v2` marker, keepUpdateCopy, upgradeLibrary and prepareLibraryMove — all deleted.
  Old-build bytes are never rewritten by launch, so the Before-app-update copy is the old build's.
- Repair leaves a package alone when the filesystem refuses a read (permission, I/O, iCloud
  `.name.icloud` placeholder) — ProjectFileTree probe, run only on packages that failed validation.
- Notice: projects whose Before-app-update copy could not be made, once per app signature.

## Dead ends
- (none yet)

## Open
- Gallery tile still says "Damaged — tap to recover" for an unreadable-now package (follow-up).

## Gotchas
- Count test uses file access times (atime): APFS updates atime on read when it is older; a premise
  assertion calibrates this.

## Next step
- Build for testing with tools/buildlock.sh, run DrawingCorrectionUpgradeLogicTests + the new UI test red.
