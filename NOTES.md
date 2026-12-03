# NOTES — TODO 16 worker (vector undo steps as deltas)

## 1. Goal and done-bar
Make a vector undo step cost what the edit changed (O(edit)), not the cel (O(N)). Undo/Redo restore exactly (ids,
order, lasso splits); never trimmed/refused for memory. Remove the whole-list snapshot path, no flag. Done bar
(AGENTS.md): logic tests per converted edit kind + a cost test (O(edit)), mutation-tested; a cold-start landscape
XCUITest (draw strokes, To Cross erase, Move a lasso split, undo all, redo all); measured before/after (undo stack bytes
after playcheck's undo phase, app peak); fast tier Debug+Release reconciled; check-ui-identifiers/helpers clean;
pbxproj dup-id `[]`; `tools/playcheck.sh` GREEN on own iPad 9 sim in Release. Finish: delete TODO 16 whole, delete
NOTES.md, rebase on origin/main, delete sim + evidence, DO NOT merge. Report short (see brief).

## 2. State
- Worktree ~/PaintWork/PaintApp-dec3-undo, branch tmp/dec3-undo from bfa4ca41. Sim UDID in ~/PaintWork/dec3-undo-udid.txt.
- Baseline worktree ~/PaintWork/PaintApp-dec3-undo-base (detached bfa4ca41) + its own sim (dec3-undo-base-udid.txt);
  baseline Release playcheck run into ~/PaintWork/dec3-undo-evidence/playcheck-base (delete both at the end).
- Code done (uncommitted until first green build): `Engine/VectorElementsDelta.swift` (new), `VectorUndoCost` rewritten in
  VectorLayer.swift, all recorders converted (see 3). Tests: VectorElementsDeltaLogicTests, VectorUndoRoundTripLogicTests
  (both in pbxproj), pricing tests in MemoryBudget/RasterResidency/LassoMove updated for delta pricing.

## 3. Decisions and why
- Delta = hunks (anchor survivor id, removed run, inserted run). Survivors = elements equal by value (`VectorElement: Equatable`) in the LIS of new positions. Chosen over id/declared-rewrite sets because it cannot
  under-declare; it errs only toward larger deltas.
- Delta applies to the *live* list (`applied(.undo/.redo, to:)`), so it needs stack discipline; a hunk with a missing
  anchor goes to the end (never loses ink).
- VectorCanvas kept-pixels (`sameStorage`) became `sameList` (identical values): a delta rebuilds a new array so storage
  identity can no longer link a restored list to the list a kept patch was cut against.
- Pricing: slots = removed+inserted counts; payload dedupe as before. `VectorUndoCost.bytes(from:to:)` kept for pre-flights
  (fill mend, clipboard); `bytes(of:)`/`kept(of:)` take deltas. Old fromLists/geometryBytes deleted.
- Removed `unchangedSource` param (Duplicate no longer holds the source list).
- Delta payload (removed strokes) is charged `.never` like before; NOT spilled to disk (the save codec cannot round-trip
  images/video/streams and points are shared with the live canvas) — report this honestly.

## 4. Dead ends
- memcmp/bitwise identity of VectorElement: REFUTED (MEASURED probe: copies differ in padding, 0 of 50 matched). Replaced by Equatable.
- UI test: Move drag via dragOnCanvas (0.15s hold) fails; use settledMoveBox + dragAcross. Cut edge of lasso is ~0.62 paper, probe the gap at 0.665.

## 5. Live hypotheses / open problems
- Undo of an in-place-repaired edit must still hit kept pixels (UndoRepairLogicTests/benches pin walks per Undo).
- Any test that mutates the canvas outside the history then undoes will now misapply (drift) — watch fast tier.

## 6. Gotchas
- Build from outside ~/Desktop; wrap in tools/simlock.sh; slots (2) are shared with other sessions — builds queue.
- pbxproj: new app source + test file need explicit ids in the UI-test target (done; rerun dup-id check after rebase).

## 7. Next step
DONE so far: logic tests, UI test VectorUndoDeltaUITests green (Debug). TODO: mutation tests, fast tier Debug+Release, check scripts, playcheck Release (compare undo= field vs playcheck-base2.out), cleanup per brief.
Old: `tools/simlock.sh xcodebuild build-for-testing ... -derivedDataPath build/DerivedData` (Debug) on the sim, fix compile
errors, then run VectorElementsDeltaLogicTests + VectorUndoRoundTripLogicTests, then the fast tier.
