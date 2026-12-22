# dec21-saves worker notes (temporary; deleted in the last commit)

## Goal and done-bar
Brief: ~/PaintWork/dec21-lane/WORKER.md + saves brief (four musts: no project replaced for old recipe
format at any time; Before-app-update copy byte-identical and restorable; repeated failure never stops
upkeep, one notice; whole-or-nothing, kill-safe, no links, main never waits, 1,000-project first launch
no slower). Faults F1-F3 in ~/PaintWork/dec21-review/saves.md, each red on 242202f1, green after, mutated.

## State
- Branch tmp/dec21-saves (worktree ~/PaintWork/PaintApp-dec21-saves) from 242202f1.
- 7b87bd39: red tests + simulator hook -simulatePreviousRecipeFormat. Red run done: red-summary.txt in
  ~/PaintWork/dec21-saves (8/8 new tests red; 4 old passed).
- Next commit: the fix. Then green build+run, mutations, covering classes.
- Simulator: UDID in ~/PaintWork/dec21-saves/udid (create it with the sandbox OFF, or simlock can't see it).

## Decisions and why
- Old recipes read where decoded: ProjectRecipeMetadata.recipe(from:decoder:) (strict decode first, then
  a v1-without-correction JSON is read as v2 with an empty correction). InterpolationRecipe's decoder stays
  current-only (AGENTS.md rule). Used by ProjectStore load and ProjectRecipeMetadata.validate, so open,
  check and restore share it. No launch conversion: deleted upgradeDrawingCorrections, keepUpdateCopy,
  upgradeLibrary/upgradeRecipes/updatedRecipe/forEachProject, prepareLibraryMove, the marker.
- Save writes v2 (ProjectStore re-encodes every recipe at each save).
- ProjectFileTree.refusesRead: repair leaves a package alone when a read is refused / `.x.icloud` placeholder.
- Snapshot: checks "already has this build's copy" before validating (retry launches read only what is
  missing); unlisted folders and unreadable-now projects count as missed -> signature not recorded.
- Notice: AppSettings.updateNotice (+ updateNoticeSignature), raised once per build, gallery banner.
- ProjectPackageLayout.AddressError.unreadable kept (E2's more truthful error), now unmatched.

## Dead ends
- Count test first used clones titled "Base": tidyEveryProject renamed them, so aged paths vanished.

## Open
- Gallery tile still offers restore for an unreadable-now package (BUGS.md entry).
- A newer build's project is replaced by this build's repair (BUGS.md entry).
- Notice banner not driven in a UI test (no way to make a copy fail from XCUITest).
- AGENTS.md "one-shot repair at launch" rule now contradicted by design; orchestrator/Kevin to rule.

## Next step
~/PaintWork/dec21-saves/build.sh build-green, then test.sh green <classes>.
