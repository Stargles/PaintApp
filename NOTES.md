# NOTES — TODO 40, owner's Dec 9 interpolation recordings (hand-off, worker 1 → successor)

## 1. Goal and done-bar (the brief's words)
Rebuild his key drawings from recordings 191748 and 191913 (first priority), then 190324/190532/191537; reproduce
the in-betweens "near the middle of the scrub" as a test RED on origin/main; fix the root cause in the engine (no
special-casing his shapes; AGENTS "no fix without the failure"); logic tests mutation-tested (commit, then mutate); a
cold-start XCUITest that draws keys, scrubs to the middle, asserts what is drawn; a cheap PlaycheckGateUITests
assertion; before/after PNGs of the middle in-betweens at 1080×810 pt in ~/PaintWork/dec9-interp-recs; scrub timing
of an unbaked in-between before/after (counts + ms, MEASURED). A case needing a ruling → owner question with images.
Finish: rebase, delete NOTES.md, update TODO 40's state line, commit, push tmp/dec9-interp. Don't merge.

## 2. State
- Worktree ~/PaintWork/PaintApp-dec9-interp, branch tmp/dec9-interp from origin/main 3b1cf43d. Engine files are
  identical to the installed d2adfd87 (`git diff d2adfd87 origin/main -- PaintSoftware/Engine/Inbetween` is empty).
- Committed efa79446: recorder gap fix — `keyDrawing` event (SceneRecording.swift `keyDrawingEvents`,
  `KeyDrawingText` encode/`elements(from:)`), ActionRecorder stale-key prune, `recording-scene.py --keys DIR`,
  test `SceneRecordingLogicTests.testTheKeysAnInBetweenIsMadeFromAreRecordedStrokeForStroke`. Debug run: 17/17 =
  17 static. Mutation-tested: dropping `keyDrawingEvents()` → 6 failures, restored (the Debug bundle in
  build/DerivedData is the MUTATED build — plain `test` rebuilds it).
- Own simulator: interp-dec9 EA19EBC7-770F-4081-9349-A6748955D81A (delete at the end). DerivedData in the worktree's
  build/DerivedData (Debug built).
- Evidence ~/PaintWork/dec9-interp-recs: the 5 recordings; projects/Untitled-EC65EF3E.paintproj (his keys for the last
  two recordings — stroke counts match exactly, package saved before the recordings); projects/Test.paintproj
  (recordings 1–3's project, but saved 00:17:03Z AFTER recording 3 with key A 1→4 strokes and recordings 1–2's key
  A467D354 deleted: recordings 1–3's keys are gone; the recorder fix means it can't happen again). The other
  projects/Untitled.paintproj is a DIFFERENT project (86DD0687), ignore.
- Harness interp-swiftc/: extract.py (package drawings → engine input: samples' positions + colour key, as
  `InbetweenSpan.strokes`), rec191748.json (A=CC26D9A1 96 strokes, C=8041337C 133; he scrubbed t 0.5 and 0.24),
  rec191913.json (A=C36CEF2C 157, C=7C4C3147 138; t 0.5). main.swift = the app's Engine/Inbetween + Engine/Deform
  compiled standalone (`xcrun swiftc -O -module-name InterpProbe <Inbetween>/*.swift <Deform>/*.swift main.swift -o
  probe`, 25 s, sandbox off). `./probe rec.json shots/x [t…]` renders frames; env OVERLAY=1 (keys red/green under
  the frame), PAIRS=1 (match diagram + per-pair log), MEASURE=1 (the two failure measures). shots/ has the pictures.

## 3. What he saw (diagnosed, MEASURED on origin/main's engine)
- 191748: keys nearly identical (body held, 17 held strokes). At t 0.5 the neck diagonal and collar vanish entirely,
  and strays appear (an eyebrow-like curve near the mouth, a scribble in the hair) — shots/ov191748-t0.50.png.
- 191913: head moves 60–140 px. Mid-way lines are fragmented/missing (face front, arm outline) plus strays.
- Measures (MEASURE=1): "vanished" = key-A ink with C ink within 30 px that has no visible (opacity>0.5) ink within
  30 px at t: 191748 6.2% at t .25, 9–11.4% at .40–.60, 3.1% at .75; 191913 2.4% / 11.2–12.4% / 6.8%.
  "stray" = visible ink >60 px from both keys: 191748 7.3% (.25), 11.7% (.40), 3.8% (.50); 191913 ≤1.2%.
- Generate 82–98 ms, scrub 0.3–2.5 ms per frame(at:) on the Mac (-O, harness; not the app's figure).

## 4. Root causes found (in the code, LineMatcher.swift `match`/`Scorer`)
a) Unmatched lines that DO have partners: ink lines are segmented differently in the two keys (191748: A5 = neck
   diagonal + loop + collar, 969 px; C25 = upper neck + neck, 771 px, left unmatched). Candidates are only
   whole-to-whole or the WHOLE shorter line against a stretch of the longer (`score`), and a candidate overlapping a
   taken stretch by >20% bins is refused — so once A5[0.01–0.37] matched C4, C25 can never take A5's remainder.
   Unmatched ink then follows R2 (A fades out .20–.45, C in .55–.80) → at .5 it is gone. That is the "near the
   middle" failure. Needs stretch-to-stretch (partial A ↔ partial C) candidates, or matching on the free remainder.
b) Wild pairs accepted: position cost and gates are normalised by the WHOLE drawing's size (`diag`): first pass
   accepts pos < 0.6·diag, second pass pos < 0.4·diag "however much it has to bend". 191748: A23→C35 moved 447 px,
   A27→C24 336, A31→C43 243 (16-px dot lines); 191913: A20→C42 1187 px, A2→C6 408, A18→C21 398. Every other line
   moved <30 px (191748). On a drawing of ~40 lines a neighbouring look-alike is only ~0.1 cost away. Tiny lines
   (len 16 = one footprint cell, dots) become their own pieces whose round-2 sheet is fitted to their own bad
   round-1 match, so the prior then "agrees" (pos 0.00 at 243 px).

## 5. Live hypotheses / open
- Fix shape (not built): judge position against the LOCAL scale (the line's length / spacing to neighbouring lines,
  or the piece's motion), not the drawing diagonal; reject a match whose displacement from its piece's motion is
  large against that; let dot-sized lines ride their neighbours instead of matching on their own; add
  partial↔partial candidates on free remainders. Unmatched ink that has nearby ink in the other key should not
  fade both ways (maybe ride + wipe). Check R2/R7 text before changing fades — R2 is a ruling.
- Procedural scenes' acceptance tests (InbetweenEngineLogicTests, InbetweenRigidLogicTests, InbetweenSeam) must stay
  green; the ball moving across the page is why gates are drawing-relative — the prior (PieceAlignment) should
  carry big motion, so local gates on pos-after-prior should be safe. Verify.

## 6. Gotchas
- `tools/buildlock.sh` waits on memory pressure (took ~15 min here). A `&` inside a run_in_background command
  detaches the job from worker-wait; run it plainly.
- BSD sed: `&` in the replacement is the match — it mangled ActionRecorder.swift once (fixed). Use python edits.
- The recording's `celTable` gives cel ids, frames and the recipe's t; `elements` only counts.

## 7. Next step
Make the red test: add the two keys as fixtures (engine-input JSON from interp-swiftc/rec191748.json and
rec191913.json, ~100–130 KB each; or the saved-format drawings via `KeyDrawingText.elements(from:)`), a new
`InbetweenOwnerScenesLogicTests` asserting vanished ≤ 2% and stray ≤ 1% at t .25–.75 (thresholds per the measures
above; red on main), add to project.pbxproj by hand (duplicate-id check), then fix §4a/§4b in LineMatcher.
