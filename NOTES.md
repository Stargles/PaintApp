# NOTES — TODO 40 R8 "rigid first" (worker hand-off, delete before merge)

## 1. Goal and done-bar (brief's words)
Register the two keys as rigidly as possible, match in the aligned frame, move matched ink as rigid pieces so a
closed shape stays closed and its strokes stay connected at every t; wipe/fade only for ink with no counterpart.
Keep R1–R7. Fix BUGS.md "the engine drops a closed outline at 2048". (The Guide → Path rename was DROPPED from this
task by the orchestrator, Dec 5: a separate worker moves the interpolate bar onto `bottomDockCard` and renames it
after this merges. Do not edit `InterpolateBar.swift`, `InterpolatePanel.swift` or `AnimationTimeline.swift`'s bar placement.)
Done = acceptance scenes (ball moved+redrawn, ball moved+turned, cube, arm, face; 1024² and 2048², one at 5000²)
+ mutation-checked logic tests: outline closed (gap ≤ stated tol) at t .25/.5/.75, matched strokes within a
rigidity tolerance after similarity, no merely-moved stroke faded, keys exact at 0/1, R7 still ink unmoved;
pictures (app's own evaluator) ball t 0/.25/.5/.75/1 before vs after + cube + arm; generate/scrub cost before/after
MEASURED; fast tier Debug+Release with counts; interpolation UI classes; pbxproj dup check; INTERPOLATION_V2 + TODO 40
updated (prune). Do not merge or push.

## 2. State
Branch `tmp/dec5-rigid` in `~/PaintWork/PaintApp-dec5-rigid`, commit `51d09d52` (engine WIP) on origin/main 8de49a54.
Nothing running. No xcodebuild run yet (engine compiled with swiftc only). pbxproj: PieceAlignment.swift added to the
test target by hand; duplicate-id check printed [].
Harness (outside repo): `~/PaintWork/dec5-rigid-evidence/harness/`
- `main.swift` → `./h <benchScene> <canvas>` prints lines/pairs/pieces, writes `<scene>-<size>.png` (t 0,.25,.5,.75,1;
  blue = key A ink, red = key C ink, alpha = opacity). Build line (from harness dir):
  `W=~/PaintWork/PaintApp-dec5-rigid; swiftc -O -o h $W/PaintSoftware/Engine/Deform/*.swift $W/PaintSoftware/Engine/Inbetween/*.swift $W/PaintSoftware/Debug/InbetweenBenchScenes.swift main.swift`
- `score/main.swift` (+render.swift) → `./new` prints the prototype fixtures' distance-to-truth; `./new <scene>` renders
  `fx-<scene>.png`. Add `$W/PaintSoftwareUITests/InbetweenSceneFixtures.swift` to the swiftc line.
- `../base/` = origin/main's Engine/Inbetween copy; build `./base` the same way for "before" numbers/pictures.
- Before pictures: base ball at 1024 = garbled (rebuild with base sources to regenerate for the owner).

## 3. What changed and why (do not undo)
- **2048 bug root cause** (not a canvas-pixel threshold): `InkLines.order` cut a loop open across `fp.dirs[a]`, one
  footprint cell's direction, which the pen's zigzag turns ~65° → loop cut along itself → outline read as a short open
  line (1024: 124 px of 354; 2048 key C: 19 px → unmatched → faded to 0 at t .5). Now `course(of:near:radius:)` (PCA
  of ink within 3 cells). Closed at 1024/1536/2048/3000/5000, lengths scale linearly. This bug was also most of the
  owner's garbled ball (outline half-matched, rest "loose").
- **PieceAlignment.fit** (R8): pieces largest first; reference = containing larger piece's fit else the whole drawing's
  *translation only* (whole ICP is pulled round by the moving part: it gave the squashed ball −22°). Landings = reference
  + C lines/pieces of size ratio 0.5–2 (≤8). At each landing a 24-step turn scan (`slide` = translation-only ICP on ≤120
  probe points); a turn kept only if misfit improves by `turnEvidence(θ)` = 0.03 + 0.025·|θ|/(π/2) of piece size
  (measured: false turns 0.010–0.016 squash ball/cube, cube-in-depth 105° false turn 0.050; true 52° turn 0.054).
  Score is two-way (piece→C and C ink near the landing→piece) else a short nose turned 90° "fits" other ink.
  Collisions (two pieces landing on the same C line) brute-forced together with a layout price (0.5 × change of the
  vector between their centres / diag): fixes the face's eye swap (each eye moves further than the eye gap).
- **LineMatcher**: `pos = posPrior` (the `min(posPrior, raw*1.1)` "stayed put" shortcut paired eyes by page proximity);
  `shapeFit` now scale-free (a foreshortened straight edge scored as a shape mismatch 0.26 vs 0.03); `cutWeight` 0.45
  per |log f| for partial stretches, + `joinedEndPrice` 0.6 per cut-off end that meets another line, only when f ≥ 0.7.
- **Pieces**: touch = max(3.5h, 0.04 diag) OR ≤ 0.2 × shorter line's length (arm's two sides 61 px apart → one piece;
  they collapsed onto each other at t .5 before).
- Engine round 1 prior = per-piece fit (+ colour hints re-based on the piece fit); sheets' fallback = piece fit.

## 4. Fixture distance-to-truth (px, Mac -O, loaded) base → now
thick 2.35→2.35, arm 4.46→4.41, ball 3.34→**1.39**, face 3.23→**1.18**, cube 11.70→11.90 (short-turn 2.55→2.73),
face coloured 1.23→1.18. Generate (fixtures, ms) base 14–30 → now 50–145: the turn scan. MUST be cut (see 5).

## 5. Open problems / live hypotheses
- **Cube trade-off**: bench cube (clean edges) needs the joined-end price for f in [0.5,0.7) (else 5 edges matched
  partly → open corners at t .5, `harness/c.png`); the sketchy fixture cube gets worse with it (short 2.73→5.61, bottom
  edges flatten, `score/cubes2.png` bottom row). Left at f ≥ 0.7. Idea not tried: price only ends where two line
  *ends* meet (corner), not any touch; or decide partial vs whole after the rigid-ink solve by residual.
- Arm fingers cross at t .5 (a2→c4 reversed); arm sides fine now.
- Ball squash bench: closed loop matched with a 30° shift (`c 0.9167…`) — slight tilt mid-way; check picture.
- `ballTurned` recovers 55° of 52° (2.5° refine).
- A seam drawn close along an outline merges into the outline's line (InkLines 30% rule) — scene moved clear; risk.
- Cost: cut the scan — fewer landings, scan only when the piece has non-round evidence, coarse probe ≤60 pts.
- Still to verify at 2048/5000 for all scenes; render all (`for s in ball ballMoved ballTurned cube arm face`).

## 6. Gotchas
- `PointCloudIndex.nearest` returns `distanceSquared`. `ARAPRegistration.refine` is private; use `similarityICP(initial:)`.
- `LinePair.c0/c1` are relative to each curve's own start — a "shift" in printouts is not a turn.
- swiftc top-level code needs `main.swift` (a file named otherwise errors "statements not allowed at top level").
- Don't run long loops in one Bash call (2-min cap) — background them.

## 7. Next step
1. Decide the cube setting (5), then cut Generate cost; re-run `./new` (fixtures) and all bench scenes at 1024/2048/5000.
2. Add logic tests (new file or `InbetweenEngineLogicTests`): closure gap = largest MST edge of visible outline ink
   ≤ 6 % of shape size + full angular coverage; rigidity = Procrustes residual of each placed stroke vs its key stroke
   ≤ residual at t=1 + 1 % size; merely-moved ball: no opacity < 1 on outline/highlight/seam except the wipe seam;
   keys exact; R7. Update existing ceilings only where improved. Mutation-check (e.g. revert `course`, drop collisions).
3. (No rename — dropped.) Run `tools/check-ui-identifiers.py`, `tools/check-ui-helpers.py` anyway.
4. Pictures via `InbetweenPicturesBench` (`-uiTestSeedInbetween ball|ballMoved|...`), costs via `InbetweenScrubBench`,
   fast tier Debug+Release per docs/TESTING.md on an own simulator under tools/simlock.sh; docs + TODO 40 + BUGS.md.
