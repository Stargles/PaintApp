# NOTES — TODO 190 (hide a layer: slow, then active layer on top), worker handoff

Temporary worker notes (~/.claude/CLAUDE.md): the successor rewrites this as its own; delete and commit the deletion before merge.

## 1. Goal and done-bar (the brief, short)
One-tap layer-stack edits (visibility, opacity tap, blend mode, effect on/off, reorder) present the **correct** picture
fast at R1 (SCHEDULER.md §2: R1 ≤ 100 ms on the iPad 9 at 5000²) and **never a wrong order**; the bake may finish
later. Measure main vs pre-scheduler base `5e5bf15a` on the iPad 9 simulator, same scene, MEASURED. UI test that times
hide → correct picture and asserts pixels, mutation-checked; logic test. Fast tier green (count reconciled), at-risk
UI classes, `tools/playcheck.sh <udid> -configuration Release` GREEN. Update TODO 190 + 20 (prune), BUGS.md,
PERFORMANCE.md. Commit on `tmp/dec5-hide`; do not merge or push. Report to the orchestrator (plain language).

## 2. State
- Worktree `~/PaintWork/PaintApp-dec5-hide`, branch `tmp/dec5-hide` from `65f132a8`.
  - `8d8f93b5` seed `-uiTestSeedHideScene` (`UITestSeeds.seedHideSceneIfRequested`, `HideScene` enum) + `HideSceneUITests`
    (pbxproj entry added, duplicate-id check printed `[]`).
  - `4bac8843` fix 1 (below) + logic test — **neither built nor run yet**.
- Base copy: `~/PaintWork/PaintApp-dec5-hide-base` = detached `5e5bf15a` + the same seed/test **uncommitted** (scratch;
  delete the worktree when done). **Built** Release build-for-testing (`build/DerivedData` there) — not yet run.
  Its seed has the old doc wording; constants match (postX 0.38, grade 0.12–0.26).
- Own simulator: iPad (9th gen) iOS 26.5, UDID in `~/PaintWork/dec5-hide-evidence/udid.txt` (9F1D4414-…). Delete at the end.
- Evidence `~/PaintWork/dec5-hide-evidence/`: owner's recording + scene.txt, run1/run2 logs, fix1.patch, run1/ video frames.

## 3. Findings (MEASURED unless marked)
- **Repro on main (8d8f93b5, Release, iPad 9 sim, run concurrently with the base build — times inflated):** tap the
  grade's eye → old picture (`rest`, stale bake) until 11.5 s; `live` at 11.8 s; **12.1–13.5 s the red active band was
  drawn over the blue post** (active over the layers above = TODO 20); correct at 13.95 s when the bake landed. Same
  shape as the owner's recording (old until 10.76, live wrong, right at 13.48). Run2 log line `HIDESCENE …`.
- **Owner's recording:** the only canvas producer between 2.3 s and 10.76 s was one `sandwichComposite` of 8,452 ms
  (the pair rebuild); 4 `bakeComposite`s of 1.8–3.9 s ran beside it; refusals 12→18 were `FrameBakeStore:521/R2` (the
  ring's `.soon` pre-decode of baked frames, `decodeLevel`'s admit) and `MetalCompositor`/`PixelOps` R3 — **not** the
  pair (R1 is never refused).
- **Why the wrong order (question 2) — code:** `CanvasView.hostCut` picks `LivePairCut.overHost` when
  `liveHostsSitBetweenTheHalves` is false = `needsCompositorOnCanvas` of the band above, which **ignored visibility**,
  so a hidden HSV layer still counted. overHost composites the frame with the active leaf hidden and the active host
  draws its **whole committed ink over it** → active above Vector 3/Layer 6. Fix 1 (`4bac8843`): `guard node.isVisible
  else { return false }` in `RenderTree.needsCompositorOnCanvas` (both compositors skip hidden nodes: Compositor.swift
  842/899, MetalCompositor 846/973). This fixes the owner's exact case (hidden grade → `aroundHost`).
- **Still open, same bug, general (TODO 20):** with the grade *visible*, any live pair (an edit's, e.g. toggling another
  layer, opacity, undo) is overHost and draws the active layer's committed ink over the upper layers until the bake.
  Base `5e5bf15a` has the same overHost code (b0d95791, Oct 10) — INFERRED same symptom on base; verify.
  Proposed fix: in an overHost cut where run == [active] and the active is not in `liveHostsBesidesTheActive`, hide
  nothing (picture = whole frame) and make the active host draw only uncommitted ink — exactly how effect layers are
  already handled (`liveMaskHosts`, `inkIsOnlyAMask`, `makeSandwichRecipe(atFrame:over: [])` = whole frame). Put the
  decision in the model (CanvasManager, logic-testable), have `hostCut` and `showAlphaAndFill` (CanvasView ~2369,
  sets `inkIsOnlyAMask`) read it. Also skips the active layer's 95 MiB committed rasterize in the mint.
  At risk: GuideOverStrokeUITests, GuideUnderLassoMoveUITests, EffectSwitchSettleUITests, SandwichCompositingUITests.
- **Why slow (question 1) — code:** after the toggle `SandwichPresentation.next` keeps `.rest` on the stale bake
  (`LivePairFit` = `.stale` → never entered from rest) until the pair for the new key lands (`→ .live`) or the bake does.
  The pair rebuild runs on `Coordinator.sandwichQueue` (plain `DispatchQueue`, `.userInitiated`, NOT a scheduler lane;
  `jobClass: JobClass.current` → answer) via `LatestWins(queue:)`; the frame's bake runs at `.later` (R3,
  FrameBaker.swift:707) — both walk the same ~7k strokes concurrently when the layer memos are gone. overHost's one
  picture is a whole-frame composite; the mint also renders the active host's committed picture
  (`LiveActivePicture.committed`). Not yet measured on the sim: where the 8.45 s goes (memos evicted → re-walk?
  striped? CPU contention with the bake?). Read `canvas.host` fields `budget:` `grantsBy:` `heldBy:` `refusedBy:`
  `bake:` during the wait, and `mainThread` spans (sandwichComposite / bakeComposite) via a recording.

- **Base `5e5bf15a` run (run3-base.log, Release, CPU 69 % idle):** the premise failed: frames 0 and 2 never baked within
  300 s (bar `0|2`), the toggle was never reached. Main baked all three in ~2–3 min. To time base's toggle, wait only for
  the *current* frame's bake (`sandwich:` = rest and the pixels graded) instead of `waitForEveryFrameBaked`, in both trees.

## 4. Dead ends
- Probes at paper x 0.7: under the layer rail (translucent; blue read 0,0,87). Moved to grade 0.19, post 0.38.

## 5. Live hypotheses
- The 8.45 s pair = re-rasterizing Vector 3 + Layer 6 (memos evicted under the 888 MiB budget) while the R3 bake walks
  the same cels at the same time; with memos held it would be ~100s of ms. Test: log rasterize-cache hits in the mint.
- Making the pair rebuild a real scheduler R1 job (`LatestWins(scheduler:key:jobClass: .answer)`) and pausing/deferring
  the R3 bake of the same frame while an R1 answer for it is running (rule 6: one R1 fans out; same-key join) may be the
  root fix for time. Check SCHEDULER_DESIGN §2 "same JobKey joins and promotes".

## 6. Gotchas
- A Release build of the UI target takes ~10 min; the initial bake of the seed takes 2–3 min on the sim (more under load).
- Edit sources only after "Test Suite … started" appears in the log (the build compiles app sources into the test target).
- XCUITest screenshot polling resolves ~0.3 s; the 100 ms bound needs an app-side measure (no edit→picture field exists).

## 7. Next step
Run base, then fix-1 head, interleaved (machine otherwise quiet), same command each:
`cd ~/PaintWork/PaintApp-dec5-hide-base && tools/simlock.sh xcodebuild test-without-building -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Release -destination "platform=iOS Simulator,id=$(cat ~/PaintWork/dec5-hide-evidence/udid.txt)" -only-testing:PaintSoftwareUITests/HideSceneUITests -parallel-testing-enabled NO -derivedDataPath build/DerivedData`
(no simlock.sh in base? copy it from the branch). Then build the general overHost fix (§3), then the timing fix.
