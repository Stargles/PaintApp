# NOTES — TODO 13 (no memory refusals / no partial work / record on every error notice)

## 1. Goal and done-bar
Brief: TODO 13 rulings — (1) a direct action (R1: stroke, erase, fill, Move, previews) is never refused for
memory; the manager makes room (evict/spill) instead; (2) every "some of it was skipped" path removed whole;
(3) every error notice saves a flight recording; (4) LongEditSessionMemoryUITests + playcheck fail on any notice.
Done-bar: logic tests mutation-tested; cold-start XCUITest (fill + Move on 5000² under pressure, no notice, whole
pictures); fast tier Debug AND Release green with totalTestCount reconciled; check-ui-identifiers/helpers clean;
touched UI classes run by -only-testing; tools/playcheck.sh GREEN; pbxproj dup-id check; do NOT merge/install.

## 2. State
Branch tmp/dec2-mem in ~/PaintWork/PaintApp-dec2-mem; head = `git log -1`.
RED ON MAIN red4.log (fill cut short at paper corner, no notice); GREEN ON FIX fix1.log (overdrafts 133–191 MiB).
Mutations M1/M2/M3 all red then restored (mut1.log, mut1b.log, mut3.log). Cheap checks clean, pbxproj dup [].
Fast tier at the MetalFillEngine-guard commit: 5809 tests (= static `func test` count 5809). Debug 5795/10 fail/4 skip,
Release 5794/11/4. The 10 asserted an ANSWER refused under headroom; fixed in 96b958c2 (refusal path reached as
background work via `JobClass.$outsideAJob.withValue(.later)`; Liquify preview test now asserts the preview is made).
fix7.log: those 6 classes + NearlyFullDevice/MemoryBudget/UndoSpill = 317 pass, 0 fail (Debug).
Release #11 = PerfBaselineTests.testTheLayeredLiveStrokePreviewCostsWhatTheRasterPathCosts (0.0289 vs 0.0210 s),
run while 2 other xcodebuild runs were live; passed in Debug. Unconfirmed — triage warm, isolated.
Running: fast tier Release on 96b958c2 (fastR2.log, fast-Release2.xcresult, second sim from udid2).
PLAYCHECK RED (playcheck.log, playcheck/test.log): all memory budgets inside (app peak 1121 MiB ≤ 1165,
backboardd peak 333 ≤ 450); fill landed; Move landed; FAILED only on the new no-notice assert: undoHistoryTrimmed=1.
Sims: D5BAE8A2-BEEE-4A2F-A728-9FC01BCF1570 and udid2 (delete when done). Worktree ~/PaintWork/PaintApp-dec2-mem-red (remove).

## 3. Decisions and why
- MemoryBudget.makeRoomLocked: an answer (R1) is never refused — evicts in the one order (budget AND valve
  shortfall), then grants past the budget (overdraft, counted `overdrafts:` census). Ask > whole app limit evicts nothing.
- Answers asking never take a `.never` entry without a spill (undo step records); system warning trim and
  `settle()` (the history's own bound, UndoHistory relies on it) may (`takingNever`).
- An answer larger than the whole app limit (total/0.48) is still refused (impossible ask, e.g. 60000² bake header;
  granting it let malloc(14 GB) succeed on the sim and the decoder crashed).
- makeRoom(for:) now asks in JobClass.current (was always .answer) — else background would overdraft too.
- Deleted MemoryPressure.Level.allocationRefused/.workRefused + all signal sites, refusalSitesField/signalledBy,
  notices outOfMemoryToDraw + workNeedsMoreMemory, MetalFillEngine `.noHeadroom`, CelContentPicture texture cap,
  CanvasManager's CanvasNotices pressure registration.
- fillNeedsMoreMemory kept only for Metal itself failing (`.unavailable`), doc rewritten.
- CanvasNotice.isFailure (= warning-triangle set) → CanvasManager.raise → ActionRecorder.noticeRaised: one flight
  per burst after 1 s, trigger `notice:<codes>`; only "manual" save shows the on-screen line.
- Sim seam: `-uiTestAppLimitMiB` (budget + live valve = limit − phys_footprint) and `-uiTestBallastMiB` (dirty RAM
  standing in for GPU memory the sim doesn't count). PAINTAPP_BALLAST_MIB env (TEST_RUNNER_ prefix) overrides 850.
- WorkRefusalNoticeLogicTests renamed NearlyFullDeviceLogicTests (pbxproj path renamed, same ids).
- Playcheck: fill asserts it landed; new Move phase after the undos; ends asserting no notice but history reports.
- SCHEDULER_DESIGN.md S4 section rewritten with the new rule.

## 4. Dead ends
- Recordings don't name refusal sites (no census in flight files); notice counters in labels are cumulative since
  launch (250 OOM before the flights). Only 2 increments seen: after a rectangle select/lift, and after an eraser stroke.
  "9 skipped" in the brief = the touch `skipped` coalescing field, not notices.
- Small box fill + small Move under ballast 700/850 were GREEN on main (asks are small in-place patches) — not a repro.
- With ballast 850 the bake never finishes (R3 waits) → test must not waitForEveryFrameBaked.

## 5. Live hypotheses
- Device-only cause: os_proc_available_memory valve (needs 2× the ask) refused R1 whole-picture renders near the
  app limit; the sim never closed it so the gate was blind. red4/fix1 support it.
- (14) flicker: a refused R1 render installed nothing → the pre-stroke picture stayed shown until a later render.
- Playcheck undoHistoryTrimmed: `MemoryBudget.settle(keeping:)` (called after a cache memo is charged —
  VectorRenderCache, DecodedFrameRing, PixelOps memo) evicts down to `total` with takingNever: true, so a cache
  memo can cost the oldest undo steps; answers' overdrafts (held > total while a fill/undo grant lives) make that
  more likely. Pre-existing design (S4/TODO 6: "undo has no cap of its own; the oldest go, the artist is told once")
  now collides with ruling 4. OWNER QUESTION: spill old undo steps to disk / drop silently / keep the notice.
  Not changed here.

## 6. Gotchas
- Don't edit sources while an xcodebuild of this tree is compiling. test-without-building reuses old binary.
- Weekly usage at 96% on Dec 2 ~07:30Z — stop new long runs at 97%.

## 7. Next step
Await owner ruling on undo trimming. Then: `grep -E "error: -\[|EXIT" ~/PaintWork/dec2-mem-evidence/fastR2.log`;
isolated warm re-run of PerfBaselineTests/testTheLayeredLiveStrokePreviewCostsWhatTheRasterPathCosts in Release;
LongEditSessionMemoryUITests/testSixtyEdits… not yet run on the fix; playcheck again after the undo decision.
