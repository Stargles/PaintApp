# NOTES — TODO 13 (no memory refusals / no partial work / record on every error notice)

## 1. Goal and done-bar
Brief: TODO 13 rulings — (1) a direct action (R1: stroke, erase, fill, Move, previews) is never refused for
memory; the manager makes room (evict/spill) instead; (2) every "some of it was skipped" path removed whole;
(3) every error notice saves a flight recording; (4) LongEditSessionMemoryUITests + playcheck fail on any notice.
Done-bar: logic tests mutation-tested; cold-start XCUITest (fill + Move on 5000² under pressure, no notice, whole
pictures); fast tier Debug AND Release green with totalTestCount reconciled; check-ui-identifiers/helpers clean;
touched UI classes run by -only-testing; tools/playcheck.sh GREEN; pbxproj dup-id check; do NOT merge/install.

## 2. State
Branch tmp/dec2-mem in ~/PaintWork/PaintApp-dec2-mem. Commit 1 (38e4adc0) = sim seam + first test. The commit
after it = the fix (see git log). Builds (Debug build-for-testing EXIT 0 before the last test edit).
Simulator: own iPad 9 sim D5BAE8A2-BEEE-4A2F-A728-9FC01BCF1570 (delete when done). Evidence ~/PaintWork/dec2-mem-evidence/.
Throwaway worktree ~/PaintWork/PaintApp-dec2-mem-red (detached at 38e4adc0 + copied LongEdit test) used ONLY to
show red on main; red4.log = run of testMoveAndFillWithTheiPadNearlyFull... on main code (check result). Remove
that worktree when done (`git worktree remove --force ~/PaintWork/PaintApp-dec2-mem-red`).
RED ON MAIN: red4.log — testMoveAndFillWithTheiPadNearlyFull... on main code: the fill did not reach the paper's
corner (0.03,0.15) (fill cut short, no notice). GREEN ON FIX: fix1.log — same test passes, census overdrafts
133–191 MiB on the fill (R1 asks the valve used to refuse). Logic suites NearlyFullDevice/MemoryBudget/UndoSpill
green (fix2.log, 56 tests).
check-ui-identifiers/helpers clean; pbxproj dup check []. Mutations all red then restored (mut1.log M1 answers
refused + M2 no flight on notice; mut3.log M3 answers take undo records; mut1b.log M1 vs the fill-engine test).
Fast tier Debug running (fastD.log, ~/PaintWork/dec2-mem-evidence/fast.sh Debug|Release <log>, DerivedData-<cfg>,
xcresult fast-<cfg>.xcresult); it was built before the MetalFillEngine guard commit.
Second sim for mutation runs: udid2 file (delete both sims when done).
NOT yet run: fast tier Release, playcheck (tools/playcheck.sh <ipad9 udid> — it erases the sim).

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
- Device-only cause: os_proc_available_memory valve (needs 2× the ask) refuses R1 whole-picture renders (95 MiB at
  5000²) when the device app sits near its limit (GPU/IOSurface memory counted on device, not in sim). Sim never
  closes the valve → gate blind. red4 (big whole-paper fill + full-row Move) tries to reproduce.
- (14) flicker: a refused R1 render installs nothing → previous (pre-stroke) picture stays shown until a later render.

## 6. Gotchas
- Don't edit sources while an xcodebuild of this tree is compiling. test-without-building reuses old binary.
- Weekly usage at 95% on Dec 2 — stop new long runs at 97%.

## 7. Next step
Read red4 result: `grep -E "PRESSURE|Test Case|EXIT" ~/PaintWork/dec2-mem-evidence/red4.log | cut -c1-600`.
Then on the fix: run logic suites MemoryBudgetLogicTests, NearlyFullDeviceLogicTests, UndoSpillLogicTests + the UI
test with -only-testing (simlock, -parallel-testing-enabled NO, own sim), then fast tier Debug+Release, playcheck.
