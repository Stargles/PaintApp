# NOTES — tmp/dec7-liquify (worker hand-off; delete before merge)

## 1. Goal and done-bar
Kevin, Dec 7, build d2adfd87: Liquify on Test1 "updates about once every 2 s", and 34 CanvasTouchAudit flights.
- Liquify: root cause with its code path; a fix so the on-screen update follows the finger (SCHEDULER R1); a
  drag→update UITest with p50/p95, Release, A/B against main and 5e5bf15a; logic pins, mutation-checked.
- Flights: triage all 34 as (a) real miss, (b) false positive or (c) unclear; fix the audit's false positives.
- One Debug gate run; static checks; PERFORMANCE rows labelled MEASURED/INFERRED; rebase last. The orchestrator merges.

## 2. State
- Branch tmp/dec7-liquify, worktree ~/PaintWork/PaintApp-dec7-liquify, tip = this commit (on b21c7769). **Not rebased.**
  Commits:
  - 74a12b8a: the `liquifyTouchDown` and `liquifyTick` spans, and the `lqshown:` field.
  - bf90d85e: the flight fix.
  - 6868cc86: the Liquify fix.
  - test fixes, then 96acd670 and c84b4642: the touch-down clock and route.
  - 80edbbee: simlock, main's copy. It drops out on rebase.
  - b21c7769: docs.
- Base side: worktree ~/PaintWork/PaintApp-dec7-liquify-base, local branch tmp/dec7-liquify-base5e5 (5f454293). It is
  5e5bf15a plus a graft: the HideScene seed, `lqshown:` (no touch-down part), and the test. Not for merge; delete the
  branch and worktree after the A/B.
- Simulator dec7-liquify, DFCC4EE4-F200-489E-B6D3-116A9458AC43: shut down. Delete it when the item closes.
- Evidence: ~/PaintWork/dec7-liquify-evidence (`run.sh`, `*.log`/`.cadence`/`.xcresult`; Kevin's recording
  20261207-201912). Delete it when the item closes.
- Flights table: side-session-notes/local_67cea0ce-…/dec7-liquify-flights.md.
- Nothing is running.

## 3. Decisions and why
- **Cause.** `LiquifySession.touchDownPicture` (CanvasManager+Liquify.swift) drew the cel as
  `CelContentPicture.Ink.ordinary` with every ink id marked rewritten. That walked every stroke in the reach (the
  screen plus one brush; 3,418 strokes on Kevin's cel) before the first live picture.
  - The recording rules out main: 226 ms busy over 2 s, max 28 ms.
  - It rules out the budget: no refusal at a Liquify site.
- **Fix, 6868cc86.** When `Frozen.standingPicture` (a new accessor: a current memo, nothing suppressed) exists, and
  nothing is posed, there is no ink placement and no stream element, the touch-down picture is the memo cut on its own
  pixel grid (`LiquifySession.cut`). It is re-checked with `LayerPicture.isCurrent` *after* the draw, because the memo
  is repaired in place and a write between check and draw would give other pixels. Otherwise it walks as before.
- **Flights.** All 34 are class (b): a two-finger pair on `canvas.scene3DTouch` during a live 3D session. CanvasView's
  `.navigationMoved` case for `.scene3DView` never counted `navigationWrites`. Now `navigateScene3D` returns whether the
  free view moved, and the pair counts it. No real misses, so nothing was added to BUGS for flights.
- **The pre-fix side for timing is this branch with the fast path off**, not origin/main. Main has no `lqshown:`
  touch-down field. The off switch is one edit in touchDownPicture: `if source.poses.isEmpty, placement.ink == nil,` →
  `if false, source.poses.isEmpty, placement.ink == nil,`.

## 4. Dead ends
- `sandwich:rest` as the test's premise: it comes before the 5000² scene is drawn, and a Debug drag hit blank paper.
  Use `currentFrameSettled`, the same predicate HideSceneUITests uses.
- `paperRect` is in the host's *normalized* coordinates. Used as point offsets, the drag moved 0.4 pt, so no Liquify.
- `PAINTAPP_BENCH` exported empty still counted as set. The test now needs a non-empty value.
- Tonight's Mac Release timings are void: the Mac was overloaded. Do not redo them on the Mac.

## 5. Live hypotheses and open problems
- **~1 s gaps mid-drag after a lift (INFERRED).** Strokes 2 and 3 (Debug, 0 % idle) had gaps up to 1,077 ms, each
  with `walks:` +1 during the drag (a live pair's walk). The suspect: the Liquify presenter (WindowSurfaceView on the
  `StrokeCanvasView.render` DeferredVectorRender group, one at a time) queues behind that pair's render. The iPad run
  decides it. If it holds, the fix is the presenter's own lane or priority, not this touch-down change.
- Pre-existing on main: `CanvasPresentationLogicTests.testNoSystemMenuIsDeclaredOverTheCanvas` fails on
  Scene3DBar.swift:85's `Menu {` (3D A4). Not this branch's; it needs its own fix.

## 6. Gotchas
- `lqshown:` is `ms,ms,…/liftMs/touchDownMs:route`.
  - Route is `cut`, or `walk-posed|placed|nosource|nomemo|other`; touchDown -1 means not made before the lift.
  - Printed per drag as `LIQUIFYCADENCE stroke=… first= p50= p95= max= lift= touchDown=ms:route walks=a->b intervals=…`,
    then `settledAfter=`, then `LIQUIFYCADENCE all n= p50= p95= max=`.
- PaintUITestCase stops at the first failure, so a bench run that fails on stroke 1 never prints strokes 2 and 3.
  Time without the bench switch; use it only as the gate.
- tools/buildlock.sh is simlock with another root: its "simlock: slots busy" lines are the *build* lock.

## 7. Next step — the iPad A/B (the orchestrator runs it, from a tree with this branch and the iPad launch fix)
Timing, all three strokes printed, Release:
```bash
IPADTEST_ALLOW_UI=1 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/LiquifyCadenceUITests
```
- The bench gate (asserts first ≤100 ms and p95 ≤100 ms per stroke): prefix `TEST_RUNNER_PAINTAPP_BENCH=1`.
- The class writes nothing to Photos.
- Sides: this branch; this branch with the §3 off switch; and the base tree (tools/ipad-test.sh copied in; its
  `lqshown:` has no touch-down part).
- Read: `grep LIQUIFYCADENCE build/ipad-test/*.log`.
- Interleave them, two or more runs per side. Then write PERFORMANCE §43's Release/iPad rows (MEASURED, with
  conditions), and close or redirect §5's gap hypothesis.
