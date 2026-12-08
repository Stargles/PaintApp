# NOTES — tmp/dec8-undorest (Undo at rest remakes the live pair, ~2 s every tool)

## 1. Goal and done-bar
TODO slowdowns item, undo row case 2 (BUGS "Undo of held ink" case 2): an Undo tapped once the bake has landed takes
~2 s for every tool (pen, eraser, fill, Move, Liquify, other layer) vs 0.29 s on 5e5bf15a. Done = a cold-start
XCUITest that undoes at rest and asserts the undone picture shows within a bound near 5e5bf15a's, plus no pair
remade from scratch where the canvas can repair one — red on the base, green after; root-cause fix (SCHEDULER: main
never waits, canvas-sized work off main); logic tests mutation-checked; Debug gate (own + touched classes + undo/
stroke/eraser/fill/Move/Liquify UI classes) under buildlock + one simlock hold; Release A/B branch vs main vs
5e5bf15a, two interleaved pairs, idle/load recorded (iPad preferred); PERFORMANCE §43 updated; rebase last; delete
sim/DerivedData/evidence. Do NOT merge. Brief: the orchestrator's message that started this session.

## 2. State
- Branch `tmp/dec8-undorest`, worktree `~/PaintWork/PaintApp-dec8-undorest`, cut from `tmp/dec7-undo` (e676268c) and
  rebased on origin/main 859d1c5b. Commits: TODO worker line; `UndoAtRestUITests` (new, in pbxproj, ids checked).
- **No product code changed yet.** Head 42d5480a (+ this NOTES commit).
- **Run 3 (Release, base = this branch before any fix, 09:01, idle 35 %, load 11.8/15.9/22.4) — MEASURED, red:**
  pen Undo at rest **2.21 s**, pen Redo at rest **2.75 s**, eraser Erase Undo **2.52 s**, eraser Cut Undo **3.03 s**;
  every one `tappedAt rest`, `pair:held`, `picture:bake@2500x2500`, **one** live pair before the picture showed,
  `r1last live_pair,0,1912/2351/2203/2940` (ms ran), and `rasterizes:` +1 per Undo (one whole-cel walk: the changed
  active layer, which is small here). Log `~/PaintWork/undorest-evidence/run3-base-release.log`.
  It stopped at the fill step's premise: the fill panel stood over the ring and took the tap (fixed in 42d5480a, not
  re-run). Fill, Move, Liquify and other-layer steps have **never run** — expect to tune their probes.
- Run command (note `-configuration Release`; without it test-without-building looks for the Debug app):
  `tools/simlock.sh xcodebuild test-without-building -project PaintSoftware.xcodeproj -scheme PaintSoftware
  -configuration Release -destination "platform=iOS Simulator,id=C5868BB7-7E1B-49CD-B020-25F76452C492"
  -only-testing:PaintSoftwareUITests/UndoAtRestUITests -parallel-testing-enabled NO -derivedDataPath
  build/DerivedDataRelease` (build first: `tools/buildlock.sh xcodebuild build-for-testing … -configuration Release
  ONLY_ACTIVE_ARCH=YES …`; the Mac's slots were queued 30–60 min at a time today).
- Simulator `undorest` C5868BB7-7E1B-49CD-B020-25F76452C492 (mine; delete at the end). Evidence:
  `~/PaintWork/undorest-evidence/`. DerivedData: `build/DerivedData` (Debug, built), `build/DerivedDataRelease`.
- Run 1 (Debug, base): void — the seeded 5000² frame never came to rest in 400 s (bar `0-2`, state `live`), BUGS'
  known Debug/loaded-Mac stall. **This test class runs in Release** (it is a timing bench on a 5000² scene).

## 3. Decisions and why
- Repro = `UndoAtRestUITests` on the HideScene seed (main has it; the ToolScene seed is only on tmp/dec7-tools —
  not grafted, to keep the two branches from conflicting). Each tool: edit, wait for rest, tap Undo, time to the
  probes reading as before the edit; prints `UNDOREST` with pairs asked before shown, `rasterizes:`, `walks:`,
  `pair:`, `picture:`, `layers:`. Bound 1.0 s (`UNDOREST_BOUND` env overrides).
- **Window from frozen element diffs, not from `VectorCanvas.Damage`**: `Damage.region` may leave arrivals unknown
  (its own doc says the render's escape check widens), so a clipped composite trusting it could leave stale pixels.
  The recipe leaves are frozen values (`VectorCanvas.Frozen.elements`, `known`), so old vs new recipe diff is exact
  and off main.

## 4. Dead ends
- Debug for this class: the seed's bake does not land on a loaded Mac (see §2).
- A "repaired bake shown at rest" (patch `sandwichFull`) was weighed and set aside: it needs a new rest-picture
  concept beside `FrameBaker`'s store/levels (§2.15: one producer of `full`).

## 5. Root cause (MEASURED in run 3 for pen/eraser) and the design
Cause: an Undo moves the key; the pair held at rest (`pair:held`) is `LivePairFit.stale`, which is never entered from
rest, so the canvas stays on the old bake until `CanvasView.mintSandwichRebuild` has composited a **whole new pair**.
On the Test1 shape the cut is `overHost` (HSV above the active layer: its leaf is graded inside the one picture), so
that is a whole-frame 5000² composite under the iPad-9 texture budget: `live_pair` ran 1.9–2.9 s with only one cel
walk (the small active layer) — **the composite itself is the cost, not re-walking the heavy layers** (my earlier
code-read guess, refuted). `halvesStillCurrent` only reuses halves of an `aroundHost` cut that do not read the
changed leaf. The change is a few hundred pixels across; the other ~99 % of the new picture equals the held one.
Design (pair repair — the answer stays the pair, as SandwichPresentation `.live` intends; only its cost changes):
1. `LivePicture` keeps the `SandwichRecipe` it was minted from (values; COW).
2. `VectorCanvas.Frozen.changedInk(since older:) -> CGRect?` (canvas points): `.null` if elements/suppressed equal;
   else diff by id — departed (old.known / `inkBounds`), arrived (new.known / `inkBounds`), rewritten (both); nil if
   the unchanged survivors change relative order, suppression differs, or an element is unboundable
   (`inkBounds(of:known:)` returns nil). `FrozenCel` wrapper: only the vector tier may differ (raster, baked,
   display, derived, pose identical), mapped to frame pixels like `paintedExtent(inFrameOf:)`.
3. Per band of the new recipe (same tree, maskStacks empty, same size/paper/quality, same cut): leaves it reads
   unchanged → reuse the held band (this subsumes `halvesStillCurrent`, delete it); changed but boundable → repair;
   else composite whole as today. Window = FrameTileKeys' rule: `cutsColumns` (every effect `readsOnlyItsOwnPixel`)
   ? ink grown by apron : full-width rows ink.y ± `StripedCompositor.apron`.
4. Repair = copy the held band's bytes into a granted frame buffer, then `FrameBaker.composite(recipe, core:,
   apron:, budgetBytes:, into:, width:)` (make it internal; it is the tiled re-bake's exact window composite, byte for
   byte the whole frame's) over the band's `frameRecipe`, then an image adopting the buffer (`PixelOps.image(adopting:
   grant:…)`). Runs inside the mint's render closure (R1 job, off main).
5. **The changed layer's window must walk, not make a whole picture**: `PixelOps.rasterizeUncached`'s `pictureFits` is true for any
   answer (`JobClass.current != .later`), so a windowed answer renders the whole cel memo = the 2 s again. Run the
   repair under `StripedCompositor.$keepsWholePictures.withValue(false)` and make that condition
   `window == nil || hasStandingPicture || (keepsWholePictures && (JobClass.current != .later || room…))`.
6. Unchanged layers' memos were standing in run 3 (one walk per pair), so their window is a crop of the memo
   (`rasterizeUncached`'s band cut) — cheap. If a memo is gone, `drawLocalContent` culls only strokes with `known`
   bounds (VectorLayer ~7634); measure before adding any culling (exact geometry only — BRUSH §12 stage 8).

## 6. Live hypotheses / open problems
- Pair was held at every at-rest Undo of run 3. If a run shows `pair:taken`, there is no base: the full-level bake
  picture is the base only for an `overHost` cut with empty `hiding` (the band is the whole frame); the shown bake was
  at 2500² (a level), so it is not a base at fit zoom.
- Other-layer Undo (active = top heavy layer, `aroundHost`): halves already reused; the 1.75 s is probably the host's
  own whole-cel render (memo evicted at rest, `refreshDisplayIfStale`). Needs its own measurement; the canvas's
  `regionBase` repair needs a standing memo, which rest drops.

## 7. Next step
Rebuild Release (test file changed) and re-run `UndoAtRestUITests` on the base to get the fill/Move/Liquify/other-layer
reds and fix their probes (screenshots: `xcrun xcresulttool export attachments`; the screen recording's last frame via
`ffmpeg -sseof -3`). Then build §5 steps 1–5 in that order with logic tests (`Frozen.changedInk` diff cases; band
reuse/repair/composite choice; the repaired band byte-equal to a whole composite on a small fixture, CPU and Metal),
commit, mutate. Then add `pairsBeforeShown`-style assertion only if the design keeps "one repaired pair" (the brief's
"no pair remade" is a hypothesis: on `overHost` the graded leaf is inside the picture, so a picture must change).
