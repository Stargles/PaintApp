# NOTES — dec21-edits (worker handoff, temporary; delete before merge)

## Goal and done-bar
Fix E1, E2, E3, E5 from ~/PaintWork/dec21-review/edits.json on the drawing candidate (4e840494). Each: failing
test red, root-cause fix, green; mutations; covering classes green in Debug; both UI lint scripts clean.
E1 and E5 also need a cold-start UI test with a screenshot looked at. Rules: ~/PaintWork/dec21-lane/WORKER.md.

## State
Branch tmp/dec21-edits in ~/PaintWork/PaintApp-dec21-edits. Evidence ~/PaintWork/dec21-edits/.
Code and tests written and committed (see git log). Not yet built at the time of writing.

## Decisions and why
- E2: `ProjectPackageLayout.resolve` turned every I/O error into `unsupportedEntry`, so the repair took an
  unreadable package for a damaged one. New case `AddressError.unreadable(URL, Error)`; every AddressError
  catcher still rethrows, so loudness elsewhere is unchanged. `upgradeRecipes` treats only `unreadable` and
  non-missing Cocoa file errors as read failures (thrown); missing/malformed stays "not ours".
- E3: `forEachProject` carries on past a failing entry and throws the first failure at the end; a link or
  special file (`ProjectFileTree.ReadError.unsupportedEntry` for that entry) is skipped, never followed.
  `upgradeLibrary` walks Projects, Backups, Trash in that order, each isolated.
- Safety copy per package: `upgradeRecipes(in:beforeChanging:)` calls `ProjectBackupManager.keepUpdateCopy`
  for Projects packages before the first write. Copies dedupe on an existing `preupdate-<sig>-` slot, are
  cloned to `.preupdate-copy` and renamed whole (an interrupted copy is never taken for finished).
- The whole-library update snapshot stays in `upgradeDrawingCorrections` (strict walk, so an unreadable
  Projects folder is never read as empty) but no longer throws; signature recorded only when the walk and
  every copy succeeded. Retries copy only what is missing.
- E5: ContentView's save gate duplicated `whenHeldEditsLand`'s list and missed Done's pending bend. The gate is
  gone; `whenHeldEditsLand` is the one answer. `-uiTestSlowPuppetMillis` seam (simulator only) for the UI test.
- E1: `handleActiveContextChanged` reuses the one-cel float's leave-the-cel rule (`leaves(layerID:celID:)`) and
  the same door (`commitVectorFloatIfNeeded` -> `landPuppetNow`) for `puppet.work.drawing`.

## Dead ends
- Moving the update snapshot to `takeUpdateSnapshotIfNeeded` (tolerant walk) would read an unreadable
  Projects folder as empty and record the signature; rejected.

## Open problems / not covered
- A tool switch after Done still lands the newest answered bend (landPuppetNow), as the ordinary Puppet does.
- ProjectLocation moves now also copy Projects packages into that library's Backups before converting.

## Gotchas
- zsh: quote `--include='*.swift'`. Bash tool cwd resets each call.

## Next step
Red build: revert fixes (keep seam), build, run the three new classes. See report draft in ~/PaintWork/dec21-edits.
