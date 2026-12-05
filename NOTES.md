# NOTES — TODO 40, step 4 hand-off (branch tmp/dec4-inb3)

## 1. Goal and done-bar
Step 4 of docs/INTERPOLATION_V2.md §7 (removal, §6): remove motion groups, grouping, tier 0, the old guide
strokes, their UI and tests — no migration (R6); update the scene recording so `SceneRecordingLogicTests`
passes. The guide-handle drag UI test (`InterpolationDragLiveUITests.testDraggingAGuidesHandleBends…`, red by
design since step 3) is removed or rewritten. `InterpolationWorkflowUITests.testInterpolateModeEndToEndFromGestureToScrub`
(TimelineAndUndoUITests.swift:922, "edit must ride motion") stays red until step 5: leave it, never skip it.
Gate: fast tier Release green (counts from the xcresult), interpolation UI classes on an iPad 9th-gen sim in
Release with the known step-5 red named, pbxproj duplicate-id check `[]`, rebased on origin/main, every deleted
test listed with its reason in the evidence folder. Steps 3–5 merge together; do not merge.

## 2. State
- Branch `tmp/dec4-inb3`, worktree `~/PaintWork/PaintApp-dec4-inb3`. Step 3 + the arm fix are committed (see
  `git log origin/main..`). Nothing running. Evidence: `~/PaintWork/dec5-inb4-evidence/` (README.md there:
  cause, test, sheets, UI results); step 3's: `~/PaintWork/dec4-inb3-evidence/` (deleted-tests.md lists the
  logic tests step 3 already deleted "for step 4/5").
- Step 4 code: not started.

## 3. Decisions and why
- The arm fix (`RigidInk.repairStill` keeps the match on either side of the still stretch) — the cube's short-turn
  score moved 2.9 → 2.55 and its test's recorded value with it. Do not revert either.
- The bench seed hides the keys' layer (`UITestSeeds.seedInbetweenIfRequested`): a visible key under the
  playhead made every bench photo look doubled. Bench + logic test share `Debug/InbetweenBenchScenes.swift`.

## 4. Dead ends
- None in step 4 yet. Reading the bench photos as engine output without checking what else the canvas draws
  cost a day: the key layer was in every picture.

## 5. Live hypotheses and open problems (step 4 scoping, from grep, not yet proven)
- `recipe.groups: [MotionGroupBinding]` is still read by Reproject (`registerReprojection`, CanvasManager+Interpolation
  ~:728/:932), local edits (`InterpolationEvaluator.planLocalEdit`, `warpedLocalEdits`), Liquify-at-t captures
  (`LiquifyDeformation`, `deformedShown`; Liquify at t is being ruled out, see below), canvas resize's lattice
  conjugation, and `isWellFormed`. Step 5 re-bases local edits onto the new motion; §4.3 keeps Reproject ("lines matched to key A's lines").
  So step 4 can remove the *groups* (MotionGroup, motionGroupID, tagging, solo/hide/arm, overlay, chips,
  MotionGrouping.swift, registerGroups, tier 0 `StrokeCorrespondence`/pairings) and the old guides (GuideStroke,
  GuidePath, GuideOverlayView, GuideRow, handles, link/duplicate, per-guide spacing chart, recipe/binding
  `guideIDs`, per-group `spacing`), but the one whole-frame lattice track those three paths ride must survive
  until step 5 replaces it (if Liquify-at-t goes, only Reproject and local edits need it). Decide its shape (keep one binding without a group id, or a plain `[Lattice]`
  track) — do not leave a `groupID` that names nothing (AGENTS.md "remove cleanly").
- 37 files mention `MotionGroup`, 22 `GuideStroke`, 18 `motionGroupID` (both targets). `SceneRecording` records
  groups/guides; `SceneRecordingLogicTests` fails on a `ProjectManifest` field it does not hold, so manifest
  removals need the recorder updated in the same change.
- `Guide*UITests` are a different feature (drawing guides) and stay (§6).
- From Liquify L2 (`tmp/dec5-liq2`, not merged): Liquify is not allowed on in-betweens (LIQUIFY.md §1; L2
  refuses with `.cannotLiquifyDerivedFrame`), so step 5 re-bases local edits only (doc §4.3/§7 corrected here).
  Evaluator code that may be dead after step 3 — remove in step 4 if so: `liquifyCaptures`, `composite(window:)`,
  `didApplyDeformation`, and the Liquify branch of `deformedShown`. Coordinate with L2's branch if it touches them.

## 6. Gotchas
- Build from the worktree, Bash sandbox disabled; actool cannot read ~/Desktop.
- A new app source a logic test touches goes into the UI-test target's PBXSourcesBuildPhase by hand
  (InbetweenBenchScenes.swift was); removing a file means removing its 2–4 pbxproj entries too.
- `InterpolationWorkflowUITests` lives in TimelineAndUndoUITests.swift; resolve classes, not file names.
- The engine compiles standalone: `swiftc -O main.swift PaintSoftware/Engine/Inbetween/*.swift
  PaintSoftware/Engine/Deform/*.swift PaintSoftwareUITests/InbetweenSceneFixtures.swift` (~30 s) — use it for
  engine hypotheses (MotionGrouping.swift is in Engine/Deform; drop it from that glob once deleted).

## 7. Next step
`grep -rln "MotionGroup\|motionGroupID\|GuideStroke\|guideIDs\|StrokeCorrespondence" PaintSoftware PaintSoftwareUITests`,
then delete from the leaves inward: Views (MotionGroupRow, GuideRow, GuideOverlayView, InterpolateBar's group/guide
UI), then CanvasManager+Interpolation's group/guide sections, then models (MotionGroup, GuideStroke, manifest
fields, `VectorStroke.motionGroupID`), then `Engine/Deform/MotionGrouping.swift` and tier 0 in ARAPRegistration.
