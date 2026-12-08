# NOTES — tmp/dec8-hsvsettle (HSV effect-switch settle), successor's notes (rewritten, Dec 8 ~12:50)

## 1. Goal and done-bar
Playcheck's last red: after switching layer 0 of the owner's scene to HSV, the bake bars not settled within 30 s (Release,
`EffectSwitchSettleUITests` with `TEST_RUNNER_PAINTAPP_BAKEBOUND=1`, `PlaycheckGateUITests` "under HSV"). Brief's list:
(1) BakeStripWalk reds — DONE; (2) mutations — DONE; (3) settle Release red on main / green on fix — main half done;
(4) regression A/B vs 5e5bf15a — DONE; (5) `tools/playcheck.sh` Release once on the fix; (6) PERFORMANCE entry (§39.3 win 5
as built), static checks (check-ui-identifiers/helpers, pbxproj dup ids), remove TODO worker line (4af149f7), delete this
file in a commit, rebase last, delete sim 9535BB6E / DerivedData / ~/PaintWork/hsv-evidence. DO NOT merge. Report to parent.

## 2. State
- Branch `tmp/dec8-hsvsettle`: 04b793f5 (predecessor's band design) → 7b27f99f (REPLACED by per-strip design) → 4b1dfb51,
  90324bd0, bea760b0 (apron test reworked). Code: `StripedCompositor.hidingGradesWithNoInkIn` called per strip in `assemble`;
  `CoreGraphicsCompositor.holdsAlpha`; RenderTree `gradesOnlyWhereItsInkIs`/`hiding`/`leavesGradingOnlyTheirInk`;
  `FrameRecipe.hiding`; `CompositeProbe.inkGradedRows`.
- Release build of the fix running at hand-off: log `~/PaintWork/hsv-evidence/build-fix-rel.log`, the A/B probe appended
  UNCOMMITTED to PaintSoftwareUITests/PlaycheckGateUITests.swift (the build script restores it after; if not:
  `git checkout -- PaintSoftwareUITests/PlaycheckGateUITests.swift`). Never commit the probe.
- Scripts in ~/PaintWork/hsv-evidence: hsv-build.sh, hsv-test.sh, hsv-ab.sh, mut/hsv-mutrun.sh.

## 3. Decisions and why
- Per strip, not bands: 04b793f5 read the graded leaf's ink before the frame's destination was held (made a whole picture
  into room the frame then needed → nil bake, refusal, BakeStripWalk :240/242/250) and composited the ink rows twice
  (rest + band → 209 walks > 200 on the hide scene, :357), and the graded strip streamed (premise :496). Per strip, the
  check runs inside `assemble`'s destination, over the strip's buffer (apron included), and no row is composited twice.
- Cost: loses the CPU stream for graded frames; with `.automatic` hidden strips resolve to CoreGraphics, ink strips to Metal.

## 4. Dead ends
- NOTES (predecessor) said the base tree's Release bundle held the probe: false — base's UI-test target is trimmed to five
  files (46aeabb5); the probe must be appended to HideSceneUITests.swift there (done, restored, bundle has it).
- Mutation chain killed twice to fix the apron test (apron of blur r=2 is 2 rows; strips[1] was clipped at the frame top).

## 5. Results so far (MEASURED)
- Debug gate (7b27f99f): 162 run = 162 static, 0 failed (6 classes incl. BakeStripWalk). Hide walks CG 62 / Metal 110 (≤200).
- Mutations: M1 never hide → 5 tests red (graded rows); M2 ink check over core only → apron test red (pixels);
  M3 hide always → 17 assertions red (pixels + graded>0). Baseline 40/40 green at bea760b0.
- EffectSwitchSettle on main Release: run 1 (predecessor, 38 % idle) RED bars never at 30 s ("2-5"); run 2 GREEN 9.10 s
  (load 70→40). Intermittent.
- A/B probe (HSV bars s): main 11.71 / 10.84 / 17.81; base 5e5bf15a: cold bake never in 300 s (run 1), HSV never in 150 s
  (run 2). Loads mostly > 24 (3×8 cores) → strictly void, but base never settles: not a regression from base.

- FIX Release (bea760b0 + probe, uncommitted, built 13:4x): EffectSwitchSettle GREEN ×2, HSV bars 10.13 / 9.07 s (load
  5→32, 32→49; idle 72 / 53 %); probe HSV 13.48 / 12.30 s. Bench graded frame (owner's scene): automatic 1.69–2.41 s
  (9–15 strips, 35–58 chunks), CG 0.71–1.27 s; normal automatic (streamed) 0.23–0.29 s. Main settles 9–18 s when not
  stalled, so the settle gain is within noise here; main's red is a stall (1 run of 5). NOT YET: playcheck.

## 6. Gotchas
- hsv-test.sh writes a RELATIVE log path inside the tree (it cds first): pass absolute paths.
- Release slot (buildlock) is one machine-wide; waits of 30–60 min behind other workers are normal.
- `hsv-test.sh` uses ONE simulator; never two jobs at once. Bench/settle need `TEST_RUNNER_` env vars.

## 7. Next step
`PLAYCHECK_OUT=~/PaintWork/hsv-evidence/playcheck tools/playcheck.sh 9535BB6E-5315-40E2-B4BE-437527D4F90D -configuration Release`
(log ~/PaintWork/hsv-evidence/playcheck.log); then section 1's (6) minus what is done (PERFORMANCE entry baf61eaf, static
checks clean).
