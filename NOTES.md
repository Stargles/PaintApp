# saves (Dec 23): hand-over notes, deleted before the branch merges
1. **Goal and done bar**: the two saved-project faults that were at the top of BUGS.md, red before and green after; one place decides
   ready / not available yet / needs a newer app / damaged, and every caller uses it. Counts matched to static, mutations red, the two
   new tiles' 1080x810 screenshots looked at, NOTES.md and own simulator deleted, report per ~/PaintWork/dec23-sprint/WORKER.md
   (Debug only, no push/merge/rebase, no iPad, no subagents). Decided by the brief: no saved-format change, nothing converted at
   launch, Backups and Trash never rewritten, truly damaged projects keep today's recovery exactly.
2. **State**: branch tmp/dec23-saves. 718b44d1 = tests + simulator hooks, old API: BUILT, never run. ee883553 = the fix,
   3ed0c8ac = two more newer-manifest shapes in the logic test: NEVER COMPILED, never run. So nothing is reproduced or proven yet: 0 tests passed, 0 run.
   Nothing running: my queued jobs were stopped in the lock queue when the 5-hour limit reached 2 % left.
   Evidence ~/PaintWork/dec23-saves: `udid` (own simulator: deleted, make a new one first, see 7), `bin/red` (218 MB copy of 718b44d1's test products; delete after the
   red run), `run.sh <bundle> <prefix> <Class>...` (runs a copy under bin/), `build.sh <log>`, `test.sh <prefix path> <Class>...`.
3. **Decisions and why**: the decision is `ProjectBackupManager.state(of:asVersion:)` -> `ProjectState`. A file whose own number is
   newer is judged only by being whole (JSON parses, named files exist), not by its contents: the last format change (recipe 1 to 2)
   added a field the old decoder refused, so "same but for the number" would repeat the fault. Damage found anywhere else still
   means damaged. Library move also leaves items that refuse a read (it copied placeholders, then deleted the originals).
   A retitle (Trash restore or Move onto a taken name) is skipped for a package that may not be replaced, so nothing in it is written.
   Three "lightweight check passes" premises in ProjectStorageIntegrityLogicTests were removed: save stage, tidy and library move now
   need the manifest to decode strictly. Say so in the report.
   Tile words: "Not available yet", "Needs a newer app version". Alerts: "Not Available Yet", "Needs a Newer Version of the App".
4. **Dead ends**: none in the code. Queuing the red run and the fix build on one DerivedData would run the wrong binary; hence bin/red.
5. **Open**: iCloud on a device unmeasured. Follow-ups to report, not fix: a whole-package placeholder (.X.paintproj.icloud) is not
   listed in the gallery; tiles refresh on appear or tap, not on foregrounding; KeptBakes.launchPass removes regenerable bakes/ in any
   package; restoring a damaged Trash entry beside a same-named project may clone it over `latest` (from reading); a newer build that
   adds layer kinds must bump geometryVersion or this build calls it damaged.
6. **Gotchas**: ids.py runs from the worktree; a project's title must match its file name or the launch pass renames it; xcodebuild and
   simctl need the sandbox off; two deletes in one second can collide on the Trash name (the test uses another tag).
   Passed already: pbxproj duplicate ids, check-ui-identifiers, check-ui-helpers, media and scheduling seams.
7. **Next**: make the simulator (sandbox off):
   `xcrun simctl create "paint-worker-saves-$(uuidgen | cut -c1-8)" com.apple.CoreSimulator.SimDeviceType.iPad-9th-generation com.apple.CoreSimulator.SimRuntime.iOS-26-5 > ~/PaintWork/dec23-saves/udid`
   Only after the orchestrator grants the lane, run in sequence. Confirm both failures before starting the green build. BUGS entries reinstated until verified.
   `~/PaintWork/dec23-saves/run.sh red red ProjectStateLogicTests ProjectStateUITests` (7 static tests at 718b44d1, expect red)
   `~/PaintWork/dec23-saves/build.sh green-build`
   Then `test.sh ~/PaintWork/dec23-saves/green` over: ProjectStateLogicTests ProjectStateUITests ProjectStorageIntegrityLogicTests
   DrawingCorrectionUpgradeLogicTests InbetweenWarpLogicTests BackupManagerLogicTests ProjectFolderLogicTests ProjectLocationLogicTests
   ProjectPackageLayoutLogicTests ProjectPackageRenameLogicTests ProjectRestoreIntegrityLogicTests SaveDamageGateLogicTests
   ProjectSaveLogicTests AutosaveLogicTests GalleryOpenLogicTests AutosaveUITests GalleryRecoveryUITests ShapeRecoveryUITests
   ProjectStorageUITests. Counts: `python3 ~/PaintWork/dec19-batch4/ids.py <prefix> <Class>...`. Look at the pictures.
   Then mutate in one build: refusesRead ignored in `state`; newer treated as damaged; restoreBackup guard; tidyEveryProject(except:)
   ignored; retitle guard; migration guard; checkFiles skipped for newer; a tile/menu mutation for the UI test.

Dec 26, lane granted. 718b44d1 red confirmed 6 failed, 1 passed of 7 matched. Original simulator app moved Later into Trash/Later__corrupt__20261225-225100.paintproj on launch. Waiting marked damaged. The original damage control passed. Removed red binary copy. Simulator udid in evidence. Green build next.
56e23552 built. ProjectStateLogicTests passed. XCUITest reached the first alert and read the correct text, but the query rejected a 140-character identifier (128 maximum). Compare full displayed labels instead. After the focused run collect counts with python3 ../dec19-batch4/ids.py ../dec23-saves/green $(cat ../dec23-saves/classes), rebuild then rerun ProjectStateUITests. Mutation script prepared in evidence/mutate.py.
Green: 479 matched, 470 passed and eight existing external-fixture skips, one XCTest query error. At e6ff7e3a the corrected test plus ProjectStorageIntegrityLogicTests and ProjectStateLogicTests passed 22/22. Mutation next: bash ../dec23-saves/mutation.sh with automatic source restoration. Delete simulator on completion.
First mutation matched 22, failed 13 including all 7 new tests and all three stricter manifest premises. Sources restored. Reviewed red gallery and all six UI screenshots. Two further review cases tracked centrally dfd68d6c, tests added for collision and pending video. Run extra-red on ProjectStateLogicTests + ProjectStateUITests.
99805a20 extra-red: 10 matched, 3 failed. Collision destroyed latest and restored one stroke instead of two. Video pending was ready and opened on both paths, direct replacement displaced it. Full UI tile failed. Async XCTest synchronous wait also stalled, so use continuation and repeat video with backup invalid too. Added collision UI.
d1741717 repeat-red: 9 matched, 3 failed. No timeout. A pending backup was accepted and its placeholder replaced the intact live clip. Collision UI actually opened both and read [1, 1] strokes rather than [1, 2]. Changes: missing files with matching iCloud placeholder refuse resolution, retitles only when the source can safely refresh a backup. Run expanded focused classes then reverse both changes for mutations.
b25b9636 expanded focused coverage 272/272 matched. Last step bash ../dec23-saves/extra-mutation.sh and delete disposable simulator, then remove NOTES and close original BUGS only.
Extra mutation matched 4/4 failed as expected. Source restored. Two original-name tiles after recovery are tracked at f8a70fd6. ProjectFolderLogicTests.testCollisionRetitleKeepsTheBackupRecoveryNameAndProjectIdentity requires distinct names. Strengthened UI and logic expectations across saving and relaunch. Run name-red, then change only staged collision title, mutate.
5c26b158 name-red 2/2 failed. Both tiles showed Harbour and title still Harbour on second open after save. Recovery retains the collision name on a damaged project's staged clone only. Test classes in namegreenclasses, mutations remove the staged call only.
