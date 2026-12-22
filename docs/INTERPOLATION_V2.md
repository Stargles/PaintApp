# Interpolation v2 — why today's engine fails, and what replaces it

TODO 40, step 1: research and prototypes only. **No app code changes. The owner decides before any code.**
Prototype code, contact sheets and timing logs: `~/PaintWork/dec4-interp-research/` (outside the repo;
all eight sheets are copied to [docs/interpolation-v2/](interpolation-v2/), scaled to 1150 px wide, 1.9 MB; full size in `sheets/`).
This supersedes VECTOR_INTERPOLATION.md's "do not research or rework it now" (TODO 40).

## 0. The short version (for the owner)

- **Why it breaks today.** When you press Generate, the engine splits your drawing into "motion groups"
  (the colours) and fits each group separately, by pulling each bit of ink to the *nearest* ink in the
  other key. On a sketchy drawing every stroke looks like it moved "differently", so one thick line of
  24 strokes gets cut into **11 groups** that each fly to a different nearest spot. Then it shows the
  two keys' results **on top of each other, each half see-through**, so anything the fits disagree on
  shows up twice. That is the "squiggles going to different places". It's in the code, not a tuning
  problem (§1).
- **What replaces it: "matched lines".** The engine gathers strokes into the *lines they draw*
  (24 overlapping strokes become one line), matches each line in key A with its line in key C, and moves
  each line as rigidly as possible. Turns travel on arcs and limbs bend at the joint, which is the
  rigidity idea you suggested. Every stroke then rides its line at its own place across it, so thick
  lines stay thick and sketchy lines stay sketchy. A line that has no partner (the side of a cube
  turning away, an ear turning out of view) fades instead of flying somewhere. No colours, no groups,
  no guide strokes as they were (they return, rebuilt: §12 R4). Your second point is in it too: the lines' positions *relative to each other* are
  held rigid while things move (§4.1 step 6), so parts do not drift apart on the way. (It cannot, on its
  own, tell which eye became which; see the next point.)
- **What it can't guess.** Some motion is truly ambiguous from two drawings. **Your cube is the clearest
  case: a cube looks the same every 90°, so "turned 58° one way" and "turned 32° the other way" end on
  the very same key C.** Left alone, the engine picks the shorter turn and draws it cleanly (2.9 px from
  that turn; today's engine is 6.4 px from it). It is a correct reading of your two drawings, just not
  the one you meant. **A drawn middle key says which way: 5.3 px from the long turn, clean on every
  frame.** For a head turn, where each eye moves about as far as the gap between the eyes, **drawing
  each eye in its own colour in both keys** fixed it: 3.4 → 1.4 px, the best result of anything. That
  is your Dec 4 ruling: the stroke colour *is* the link, so there is no Link tool (§12 R3). Colours on
  the cube's edges push it the long way too, but untidily (9.9 px); a middle key is the answer there,
  as you said. Today's engine is no better on either; it hides the wrong guess under a see-through
  double image.
- **Speed.** Scrubbing only moves points the engine has already worked out: 2.0 ms a step at 1000
  strokes on the Mac against today's 58 ms (MEASURED, §5). Generating at 1000 strokes takes 0.29 s on
  the Mac against today's 10.2 s (MEASURED), roughly 0.4–0.6 s on the iPad 9 (INFERRED), off the
  main thread and cancellable. Matching does not grow with stroke count at all; only reading the
  strokes does.

- **Your Dec 4 answers are folded in (§12):** the texture hand-over is a *wipe* along each line, so no
  line is ever two half-strength copies; ink with no partner fades, staggered so the outgoing and
  incoming never both sit at 50 %; **guide strokes stay**, rebuilt on the new engine: one stroke
  drawn from an object in key A to where it lands sets its path and, by how fast you drew it, its
  easing (prototyped on the ball); old documents get no legacy support. **Links are your stroke
  colours**: parts drawn in the same colour in both keys stay paired (the face's eyes, 1.4 px), with no
  Link tool; a middle key settles turns like the cube's. Per-part easing is a guide's job, not a
  separate control. **Ink drawn in the same place
  in both keys does not move**: a copied stroke is held exactly, a re-sketched still line is pinned
  (the arm's torso strayed 10 px before, 2.9 px now). Things turning out of view could *fold* away
  instead of fading, read from how the lines beside them foreshorten (proposed, not built: §12 R7).

## 1. Why today's engine fails — found in the code, shown in the prototype

The prototype ran **today's real engine**: `Engine/Deform/*.swift` copied verbatim from `origin/main`
`8d4ebe1b`, driven by a port of `CanvasManager+Interpolation.swift`'s static registration
(`registerGroups`, `registerWholeFrameGroup`, `assign`, `RegistrationFrame`) and
`InterpolationEvaluator.evaluate`'s forward/backward cross-fade (`proto/Today.swift`). These are its
pictures, not an imitation. Five causes, in order of how much they hurt:

1. **Automatic motion grouping over-splits anything hand-drawn.** `MotionGrouping.group` splits a group
   when a stroke's residual exceeds `residualThreshold = 3` canvas points (`MotionGrouping.swift`
   `Options`), then cuts the split by spatial connectivity, up to `maxGroups = 12`. Hand-drawn keys are
   never the same drawing twice: every sketchy stroke is more than 3 pt from "where the group's motion
   says it should be", so the drawing is cut up by the noise in the drawing, not by the motion.
   MEASURED in the prototype: **one thick line of 24 strokes → 11 groups**; a face → 8; the ball → 4
   (its highlight became its own group and was left behind, [ball.png](interpolation-v2/ball.png)); the arm → 4; the
   cube → 3. Each group gets its own lattice and its own fit (`registerGroups`, `CanvasManager+Interpolation.swift:988`),
   so pieces of one line travel to different places. **This is the owner's "moves each stroke individually".**
   The colours the owner sees are these invented groups (`motionGroupPalette`).
2. **When the two keys happen to have the same stroke count, strokes are paired one to one by centroid**
   (tier 0, `ARAPRegistration.StrokeCorrespondence` / `pairings`, greedy nearest centroid), and those
   pairings *replace* the ink-to-ink pull. With sketchy re-traced strokes the pairings are arbitrary:
   which of 24 overlapping strokes is "the same" as which of the other 24 has no answer. The thick line
   (24 vs 24) took this path.
3. **The ink-to-ink pull is "nearest ink".** `ARAPRegistration.fit` → `matchTargets` pulls each sample
   to its nearest target point. Nearest ink gives a line no reason to slide along itself, so an S
   bending into a C keeps the wrong ends together, and one ICP restart (`icpRestarts: 1`, kept for the
   180° tie, VECTOR_INTERPOLATION §3 fact 3) cannot find a large turn.
4. **The in-between is two drawings cross-faded.** `evaluate` returns keyframe A warped forward at
   opacity 1−t *and* keyframe C warped backward at opacity t (`InterpolationEvaluator.swift:168–188`,
   composited at `:702–705`). Wherever the two fits disagree, the artist sees both: a straight arm and a
   bent arm, half see-through, at the same time ([arm.png](interpolation-v2/arm.png), top row). Ink that has no partner (a
   cube face turning away) is never faded on purpose; it is ghosted by the same blend.
5. **The warp is a sheet over the empty page.** A lattice about ten cells across (`latticeCellSize`)
   covers the drawing's bounding box. To fold a forearm up, it has to crush the empty cells inside the
   elbow, and it cannot let two lines cross. Prototype candidate B (the same sheet, fed a much better
   ink-to-ink match) showed this directly: the matching got better and the arm still crumpled.

Two costs, from the code: scrubbing rebuilds the ARAP factorisation and re-embeds both keys on every
slider tick (VECTOR_INTERPOLATION §4 item 24; `ScrubSession` was designed and never built), and
grouping is O(strokes²) per group (item 4).

## 2. Survey — what exists, judged on the owner's constraints

No machine learning (owner). Judged on: overlapping/thick strokes, unmatched counts, occlusion (the
cube), cost against stroke count, real-time scrub.

| Family | Examples | Thick/sketchy | N:M strokes | Occlusion | Cost vs strokes | Scrub | Verdict |
|---|---|---|---|---|---|---|---|
| **Stroke-to-stroke correspondence** | BetweenIT (Whited et al. 2010), CACANi | Poor: needs clean strokes drawn in the same order | No (artist draws matching strokes) | Manual (CACANi hides strokes by hand) | O(strokes) | Fast | Wrong unit for sketchy art. BetweenIT's *motion* (log-spiral paths, curvature averaging) is good and reusable. |
| **Space-time topology** | Dalstein et al., Vector Animation Complex (2015) | Needs a clean vector graph | Yes, by explicit topology events | Yes, but authored | — | Fast | A data structure for authoring topology changes, not an automatic in-betweener. Too much for "simple to use". |
| **Image registration (ARAP on pixels)** | Sýkora et al. 2009 (block matching + ARAP); today's engine is a point version | Good (ink is ink) | Yes | Fades by mismatch | Depends on image size, not strokes | Fast once fitted | A smooth sheet cannot fold or cross. Prototype B failed big motions (ball, arm). |
| **Distance-field / shape blend** | SDF morphing | Good | Yes | Blurs | Grid-sized | Grid-sized | Lines further apart than their own width **vanish mid-way** (prototype C). Output is a blob, not strokes. Rejected. |
| **Optimal transport / displacement interpolation** | Bonneel et al. 2011 | Good | Yes | Mass splits | Heavy (transport solve) | Fast after | Moves "mass", not lines: a line splits into a cloud when its partner is ambiguous. Too costly to generate. Rejected. |
| **Non-rigid point registration** | Coherent Point Drift (Myronenko & Song) | Good if ink is de-duplicated | Partly | Poor (struggles with missing data) | O(points²) per step | Fast after | Same failure as B on big motions. Useful idea kept: count ink once, not per stroke. |
| **ARAP shape interpolation** | Alexa et al. 2000; Sederberg et al. 1993 (intrinsic) | n/a (needs correspondence) | n/a | n/a | Small sparse solve | One back-substitution | **The right way to move things once matched.** Used in L. |
| **Sketch consolidation** | StrokeAggregator (Liu et al. 2018) | This is exactly "many strokes are one line" | — | — | O(strokes) | — | The right idea for grouping strokes into lines. L uses a much simpler geometric version. |
| **Learned occlusion-aware matching** | LayerInbetween (2026), JoSTC (2024) | Good | Yes | Yes | GPU network | — | Machine learning: excluded by the owner. Confirms occlusion is still a research problem. |

**What the literature agrees on:** (a) correspondence is the hard part, and no non-learned method solves
it fully automatically for large motion with occlusion; production tools (CACANi, frite's lasso
tools, BetweenIT) all give the artist a way to correct it. (b) Once matched, rigid-as-possible
interpolation is what makes motion look drawn instead of morphed.

Sources: [BetweenIT (Whited et al., EG 2010)](https://media.disneyanimation.com/uploads/production/publication_asset/120/asset/Whi10.pdf);
[Vector Animation Complex (Dalstein et al. 2015)](https://www.borisdalstein.com/research/vac/vac.pdf);
[ARAP image registration for cartoons (Sýkora et al. 2009)](https://dcgi.fel.cvut.cz/~sykorad/deform);
[ARAP shape interpolation (Alexa et al. 2000)](https://www.tau.ac.il/~levin/arap.pdf);
[StrokeAggregator (Liu et al. 2018)](https://www.cs.ubc.ca/labs/imager/tr/2018/StrokeAggregator/StrokeAggregator_authorversion.pdf);
[Displacement interpolation (Bonneel et al. 2011)](https://www.cs.ubc.ca/tr/2011/tr-2011-02);
[LayerInbetween (2026)](https://markmohr.github.io/LayerInbetween/), [JoSTC (2024)](https://markmohr.github.io/JoSTC)
(both describe CACANi's manual stroke order and hidden-stroke workflow);
frite / Inria RR-9559 as already cited in VECTOR_INTERPOLATION §3.

## 3. Prototypes

**Built** (`~/PaintWork/dec4-interp-research/proto/`, standalone Swift, ~1,900 lines, runs on the Mac
with the app's own `Engine/Deform` code): procedural test drawings with sketchy, overshooting,
re-traced strokes drawn independently for each key, in shuffled order, so stroke counts and order
differ between keys the way an artist's do (`Drawings.swift`). Every scene also has its **true**
in-between, so each picture carries a number: the average distance in canvas pixels between what the
engine drew and where the lines truly are (lower is better; it weighs see-through ink by its opacity).

Candidates (each judged on the five scenes):

- **Today** — the real engine (§1).
- **L: matched lines** — the recommendation (§4).
- **B: one smooth sheet** — today's lattice warp and cross-fade, but registered ink-to-ink with the ink
  counted once and matched in both directions; no stroke pairing and no groups. Tests "is it only the
  matching?" Answer: no. This is also the owner's "wrap an ARAP mesh around everything, so strokes
  close together move together" (Dec 4): a mesh over the page also ties together ink that is only
  near across empty paper, so a forearm folding towards the upper arm crushes the paper between them,
  and a sheet cannot fold or cross. L keeps the idea where it works: its rigid mesh is built on the ink
  only, joining lines that touch strongly and nearby pieces weakly (§4.1 step 6).
- **C: shape blend** — blending the two drawings' distance fields. Needs no matching at all.
- (An "ink matching" variant of B, which corrected each bit of ink along its own line, is in the
  code as `InkEngine`. It behaved like B and was dropped from the sheets.)

**Contact sheets** (keys, 20/40/60/80 %, faint blue = the truth):

| Scene | What it tests | Sheet |
|---|---|---|
| Thick line, S becomes C | 24 overlapping re-traced strokes per key (today: tier-0 pairing, 11 groups) | [thick.png](interpolation-v2/thick.png) |
| Arm bending at the elbow, torso still | a large local turn beside ink that must not move | [arm.png](interpolation-v2/arm.png) |
| Ball falling and squashing on the ground | a moving shape touching a still line; a small highlight | [ball.png](interpolation-v2/ball.png) |
| Face turning a little | ears appear and disappear; eyes move about their own spacing | [face.png](interpolation-v2/face.png) |
| Cube turning ~58° | a face turns away, another turns in; edges move about as far as their neighbours; a cube looks the same every 90°, so the keys also fit a 32° turn the other way | [cube.png](interpolation-v2/cube.png) (its third row scores the same L frames against that shorter turn) |
| Hand-over and unmatched ink (§12 R1, R2) | the face with its eyes linked by colour, and the cube's first half, at 30–70 %, three hand-over styles | [handover_face.png](interpolation-v2/handover_face.png), [handover_cube.png](interpolation-v2/handover_cube.png) |
| Guide strokes (§12 R4) | the ball on a drawn arc, with even timing and with the pen slowing | [guide_ball.png](interpolation-v2/guide_ball.png) |

Each sheet's rows: today's engine (key A tinted with the colour groups it made), L, L with colour links or a
middle key where tested, B, C.

**Average distance from the truth, px** (over the four in-betweens; MEASURED, `sheets/scores.tsv`):

| Scene | Today | **L** | L + colour links | L + a drawn middle key | B: one sheet | C: shape blend |
|---|---|---|---|---|---|---|
| thick | 4.3 | **2.4** | — | — | 6.7 | 15.4 |
| arm | 7.1 | **4.8** | — | — | 7.4 | 19.1 |
| ball | **2.6** | 3.4 | — | — | 29.7 | 26.5 |
| face | 3.1 | 3.4 | **1.4** | — | 4.8 | 4.5 |
| cube (the 58° turn) | 8.9 | 11.9 | 9.9 | **5.3** | 7.1 | 12.6 |
| cube, against the shorter 32° turn | 6.4 | **2.9** | 13.8 | 1.9 (a middle key drawn for that turn) | 7.6 | 11.5 |

The table is the prototype's. **The app's engine (TODO 40 steps 1–2, `InbetweenEngineLogicTests`) measures the arm at
4.46 px and the re-sketched torso stray at 2.68 px**, after strokes were rebuilt in the solved samples' frame so keys land
exactly at t = 0 and 1 (they were up to 14 px off). That fix made scrub about 1.6× slower per step (1.1 → 1.8 ms at 1,000
strokes, MEASURED swiftc -O on the Mac); generation is unchanged (11 / 31 / 184 ms at 8 / 100 / 1,000 strokes).

**Reading the pictures honestly:**

- **The number flatters today's engine; look at the pictures.** The score weighs see-through ink by its
  opacity, so today's two half-transparent copies straddling the truth average out to a decent number.
  On the sheets, today draws a straight arm and a bent arm at once ([arm.png](interpolation-v2/arm.png)),
  two balls with the highlight left behind in mid-air ([ball.png](interpolation-v2/ball.png)), doubled
  eyes, and a thick line in 11 fragments. L draws one solid drawing on every frame, in all five scenes.
- **Thick line: L is clearly best** (2.4 vs 4.3). It stays one thick, sketchy line and slides into the C.
- **Arm: L is better** (4.8 vs 7.1). L swings the forearm round as one rigid piece; today cross-fades.
  L's path is a little off the truth's (it spreads the turn over the whole arm rather than exactly at
  the elbow). Holding the arm's layout rigid against the torso, the owner's second point, cost ~1 px
  (6.2 → 6.9) and was kept: it is what stops parts drifting apart elsewhere. Pinning the torso, which
  is drawn in the same place in both keys (the owner's still rule, §12 R7), won that back and more
  (6.9 → 4.8): the re-sketched torso no longer slides 10 px along itself.
- **Ball: both fine** (2.6 vs 3.4). L keeps the highlight on the ball and the ground still.
- **Face: needs a link.** Without one L swaps the eyes mid-way: each eye moves about as far as the gap
  between them, which two drawings cannot settle. Drawing each eye in its own colour in both keys
  (§12 R3; it replaced the two drags first tried, which scored the same) gives 1.4 px, the best result
  in the study.
- **Cube: two right answers, and the engine takes the shorter.** A cube looks the same every 90°, so
  key A turned +58° and key A turned −32° are the *same* key C drawing. L reads it as the −32° turn: in
  its frames every edge slides the short way, faces foreshorten correctly and nothing ghosts (2.9 px
  from that turn, sheet row 3; today 6.4). Against the +58° turn the scene was built with, the same
  frames score 11.9. So the cube was never a foreshortening problem: once the lines are paired the way
  the artist meant, the motion is right (1.9 px with a middle key drawn for the short turn, 5.3 px with
  one drawn for the long turn, clean on every frame). It is a "which way did it turn" problem, and only
  the artist knows. A middle key answers it cleanly. Colour links on the four vertical edges answer it untidily (9.9 px: they pull
  the cube the long way, but some top edges still overlap).
- **Tried and dropped: a layout term in the *matcher*** ("neighbouring lines must move alike" when
  deciding what matches what). It helped the cube with a middle key (6.3 → 5.3) and broke the face
  (3.4 → 7.4): a head turn is not a rigid motion on paper, so the term prefers "the features stay put".
  Layout rigidity therefore lives in the motion solve (step 6), where it is right, and not in matching.
  (`LAYOUT_LAMBDA` in the prototype re-enables it.)

(Scores are from the final run, with the R1/R2 hand-over and the R7 still rule; the second-pass numbers
below were measured before them, so they differ by up to 0.5 px, and the arm by 2 px.)

**Second pass (the orchestrator's review of the first sheets).** Fixed, each a defect visible in the
sheets, each now in the prototype by default:

1. *A straight stray line flying off the top of the thick S (20–40 %).* One footprint spot at the S's
   tip was cut off from the rest when the line was ordered, and an unreachable spot was given the
   middle of the line as its position: one stroke point rode 113 px from home. Unreached spots now
   take their nearest reached neighbour's position. (Also: a stroke partly on and partly off its matched
   stretch no longer splits between two motions.)
2. *The middle-key cube going wild at 60–80 %.* Not the matcher's loose second pass, as first guessed:
   it never fired on the cube. Ink past the end of a matched stretch was laid out *straight* along the
   end's direction, by arc length, so a line running round a corner became a spike. It now keeps its
   true offset in the end's frame (a rigid tail), and ink that no match covers fades out by the middle
   (A's) or in after it (C's), since where it travels is a guess.
3. *A horizontal edge becoming a vertical one.* Shape cost cannot see orientation (a straight edge
   matches any straight edge), and a short stretch near a corner hardly moves. A match now costs more
   the further the stretch turns from where the prior says it points (middle-key cube 6.2 → 4.8).
4. *Each matched sample's turn* is now measured along its own line, not averaged with nearby samples of
   other lines, which mixed two edges' turns at a corner (short-turn cube 3.1 → 2.5, arm 7.1 → 6.9).
5. *Links* no longer allow the "it stayed put" shortcut in matching, which pinned the cube's outline
   while the links pulled the other way (links on the cube 13.1 → 9.0). (These were drags, before
   R3 made the colour the link; colour links take the same path through the engine.)

Tried and dropped in this pass: **cutting strokes at sharp corners** (arm 7.0 → 10.0, face 3.4 → 4.9,
cube unchanged; `CORNERS=1`), and **a search over whole-drawing motion guesses** scored by unexplained
ink plus distortion from one affine motion (no change on the cube, face 3.4 → 3.8; `GUESSES=1`). The
orchestrator suggested **affine/polar or homography motion** to make the cube foreshorten. It was not
built: the short-turn row shows L already foreshortens the cube correctly once the lines are paired
the intended way, so the failure was in pairing, not in the motion model.

**Timings** — MEASURED on the 8-core M1 Pro, Release (`-O`), single thread, best of 3; the Mac was
loaded by other sessions (load average 9–13 during the final run, after the R7 still rule; earlier runs
at load 5–37 gave the same figures within 10 %), so these are upper bounds. "Arm drawn with N
strokes" per key, ~30–60 samples a stroke. Generate = everything done once when Generate is pressed.
Scrub = computing every stroke's points at a new *t* (what a slider tick costs before drawing; drawing
the strokes is the app's ordinary renderer and is the same for every candidate).

| Strokes per key | Points (both keys) | Today: generate | Today: scrub step | B: generate | B: scrub | **L: generate** | **L: scrub step** | C: generate | C: scrub |
|---|---|---|---|---|---|---|---|---|---|
| 10 | 507 | 26 ms | 1.7 ms | 81 ms | 0.10 ms | **15 ms** | **0.13 ms** | 4 ms | 0.05 ms |
| 100 | 7,922 | 910 ms | 6.2 ms | 292 ms | 0.14 ms | **43 ms** | **0.30 ms** | 5 ms | 0.09 ms |
| 1000 | 78,025 | 10,203 ms | 58 ms | 490 ms | 0.59 ms | **295 ms** | **2.0 ms** | 17 ms | 0.10 ms |

(`~/PaintWork/dec4-interp-research/timings.txt`. Today's scrub rebuilds the interpolator on every
tick, as shipped. Today made 7, 12 and 12 groups. C is fast and draws nothing useful, so it is not a
contender. All MEASURED.)

**Where L's generate time goes at 1000 strokes** (MEASURED, end of `timings.txt`): strokes → lines
105 ms, strokes onto lines 149 ms, footprints 10 ms; matching and fitting 16 ms, pieces 1.4 ms, the
rigid-ink factorisation 1.5 ms. The last three depend on the number of *lines* (5 here), not strokes. The first
build grouped strokes into lines by comparing every pair of overlapping points: 2,336 ms at 1000
strokes, quadratic in how many strokes pile on one spot. It was replaced by an occupancy grid (each
cell remembers which lines already pass through it), which is linear in ink and gave identical results
on all five scenes.

## 4. The recommendation: "matched lines"

### 4.1 Pipeline (what Generate does)

1. **Ink lines.** Strokes that overlap a good part of each other and run the same way there are one
   line (union-find over a spatial hash of resampled stroke points; proto `strokeLines`). Touching is
   not overlapping: a ball resting on the ground stays two lines. 24 overlapping strokes → 1 line.
   This is the geometric replacement for colour groups and it is invisible to the artist.
2. **Centreline.** Each line's ink, counted once on a grid (many strokes over one spot are one spot),
   is ordered along its length by a shortest-path walk cut open at one end (so loops work), and binned
   into a smooth centreline (`orderLine`). A loop is cut open across the line's own course there (the
   main axis of its ink over three cells), never across one cell's pen direction: that cut a 2048² ball's
   outline along itself and read it as a short open line (R8).
2a. **Rigid first** (§12 R8, `PieceAlignment`). Before any line is matched, each piece of key A (step 5)
   is laid onto key C turned and moved, never bent: largest first, a piece drawn inside another (an eye
   in a head) starting from that one's motion, any other from where the whole drawing went. Each piece
   tries landing where that reference takes it and on every key-C line or piece of about its size; at
   each, every 45° of turn is slid onto key C's ink roughly, the best four landings finely (to 2.5°).
   The fit with the least ink left off key C, both ways, wins; a turn has to earn its place (1.5 % of
   the piece's size less misfit, 1.5 % more per quarter turn — a round ball fits any turn of itself).
   Pieces inside one piece, and pieces that would land on the same key-C line, choose together, paying
   for what their choice changes in how they sit relative to each other: a face's eyes keep their sides.
3. **Match lines between keys.** Every A line against every C line, whole-to-whole and
   shorter-against-a-stretch-of-the-longer (so one line can become two, and part of a line can have no
   partner), both directions, every start point for loops. Cost = position (after a prior) + shape
   (rigid per half, plus a price for bending at one joint: the owner's "cost for how much they warp") +
   length + a small "didn't spin" term that settles the end-for-end tie a straight line has (the 180°
   flips) + a price for turning away from the direction the prior predicts (a straight edge matches
   any straight edge on shape alone). Position is read only in step 2a's aligned frame. Shape is
   compared up to scale (an edge that only got shorter is the same shape); cutting a line short of a
   corner, anywhere but where it meets another line, costs more, so an edge turning in depth is
   matched corner to corner and the corners stay joined. Greedy cheapest-first with coverage
   bookkeeping, then trades: two matches swap partners when that is cheaper together, and a match gives
   its partner to an unmatched line when both lines then match for less than leaving two unmatched.
   Two rounds: the first's prior is step 2a's fit, the second uses each piece's fitted motion
   (`LineMatcher`).
4. **Colour links, optional** (owner ruling, §12 R3). The artist's own stroke colour is the link:
   strokes of different colours never join into one line, and a line only matches a line of its own
   colour (a hard rule in matching). Each colour drawn in both keys also steers the first round's
   prior: the colour's ink centre in A goes to its centre in C, and nearby lines follow. A drawing in
   one colour has no constraint at all. Colour never means a motion group or its own timing. Two
   coloured eyes fixed the face; on the cube coloured edges help only partly (§3).
5. **Pieces.** Lines that touch in key A form a piece (the ball, the ground, the arm): within 4 % of the
   drawing, or within a fifth of the shorter line's length (an arm's two sides). Each piece moves
   on its own, which is what today's groups were for, found by geometry instead of by motion noise.
5a. **Still ink stays still** (owner, Dec 4; §12 R7). A stroke that is identical in both keys (same
   points, each within half a pixel) is *held*: drawn as it is, at full strength, on every frame, and
   its key-C copy is never shown. A matched pair whose A ink lies on its C line (every sample within
   ~2 ink widths) is re-paired over the stretch the two share and *pinned* in the solve: it does not
   move, turn or scale, and its neighbours bend around it. Re-sketching a still line counts as still.
   Only the still stretch is pinned: the rest of the match stays matched (step 3's bench arm, one stroke
   a side from shoulder to wrist, upper arm still, forearm bent 80°, cross-faded its forearm at 19.4 px
   while the pair was cut down to the still half; 7.6 px once the rest stayed matched).
6. **Rigid ink, and a rigid layout.** The matched centreline samples of the whole drawing are the
   vertices of one graph. Edges run along each line and to the nearest samples of other lines in the
   same piece, at full strength, so an arm keeps its thickness. Weaker edges (a tenth of the strength)
   run to the nearest samples of *other* pieces, so the eyes keep their place in the face and the
   ball its place over the ground: the owner's "the position of the strokes relative to the other
   strokes defines the shape". Each vertex gets the rotation and scale its own piece's neighbourhood
   makes between A and C. At any *t* each vertex turns by *t* of its angle, and one sparse
   least-squares solve reconciles them all (Alexa-style ARAP interpolation on the ink, not on the page;
   it reuses `DeformFactorization` unchanged). The per-vertex residual at *t* = 1 is added in linearly,
   so both keys are reproduced exactly. **This is what made the forearm swing round the elbow instead
   of crumpling (arm: 13.4 px under a lattice → 6.2 px per piece → 7.0 px with the layout held → 4.8 px with the
   still torso pinned, step 5a).**
7. **Strokes ride lines.** Every stroke sample stores which matched stretch it is on, how far along
   (*u*), how far across (*d*), and how far past the end (*ext*, for overshoots). At *t* the sample is
   placed at the stretch's point *u*, *d* along its normal. A's strokes and C's strokes land on the
   same moving line, so there is no ghost. A's texture hands over to C's as a **wipe along each line**
   between 40 % and 60 % of the way (§12 R1). Ink with no partner rides, as a whole stroke, rigidly
   with the nearest matched ink, and fades: A's out over 20–45 %, C's in over 55–80 % (§12 R2).
8. **Guides, optional** (§12 R4): a guided piece's centre is moved onto its guide after the solve, at
   the arc-length position the pen's timing gives for *t*.

### 4.2 Why this one

- **It works on the unit artists actually draw in.** A line is what the artist meant; strokes are how
  they happened to draw it. Matching lines makes stroke count, order, direction and overlap irrelevant.
- **It fixes all five causes in §1**: no motion-noise grouping (pieces are by touch), no stroke
  pairing, no nearest-ink pulls, no cross-fade ghost, no sheet over the empty page.
- **Unmatched ink has an honest answer**, fading, which is what the frite paper recommends (VECTOR_INTERPOLATION §3).
- **Correction needs no new tool**: draw the parts that must stay paired in the same colour in both
  keys, or draw a middle key; no tagging, no drags, no groups.
- **Cost depends on ink, not strokes** (§5): matching is over lines (tens), the solve is over matched
  samples (hundreds), and only reading the strokes is linear in stroke count.

### 4.3 What an in-between stores (the data model)

- A generated drawing in-between stores its recipe (references, *t*, spacing, local edits and any
  drawing correction). The renderer derives the drawing on each read through `DerivedCelContent`.
- **Lines, matches, pieces and per-sample (u, d, ext) are a cache**, computed from the two keys and
  thrown away when either key changes. They are never saved as document truth and nothing in the
  document refers to them, so redrawing a key can never leave a stale pairing behind (the constraint
  VECTOR_INTERPOLATION §4 item 36 asked to keep: nothing records "stroke X pairs with stroke Y").
  Optionally persisted beside the recipe with a content fingerprint, purely to skip recomputing on
  open.
- **Links add no data at all**: they are the strokes' own colour, which the strokes already store
  (§12 R3).
- **Guides belong to the span**: each a polyline with the stylus's timestamps, in
  canvas space, keyed by the span's two keys (`InterpolationGuide`, document-level, so every in-between
  of the span follows it) and attached by geometry when Generate runs (never by stroke or group ids).
  They add no ink either.
- **Removed from the recipe**: `groups: [MotionGroupBinding]` (per-group lattices), `guideIDs`, and the
  per-group `spacing` override. The document loses `motionGroups` and `guideStrokes`; strokes lose
  `motionGroupID` (§6).
- **Kept**: `spacing` (the frame's easing), `localEdits` (drawing at an in-between: an edit stroke is
  carried by the nearest line's motion, as it is carried by the lattice today), Convert to Drawing (was Commit), and Reproject (the
  drawn cel's lines are matched to key A's lines and ride their motion, instead of being registered
  through a lattice).
- **Liquify and Puppet Warp** correct one drawing in-between (owner, Dec 6 and Dec 19). Use either
  button beside Timing. Liquify applies on lift. Puppet opens directly on the drawing, with no Move
  box. Tap to pin, drag an existing pin or drag from unpinned ink to bend. Undo steps through the pin
  actions until Done. Done records one bend and Cancel leaves the drawing as it was. While Done is
  finishing, Undo and Redo wait until the change appears as a single step. The graph editor’s tweened
  frames retain their own tool rules.

#### How a corrected line follows the drawing

The warp lane uses the same brush field or Puppet lattice as ordinary ink. It moves the two sources
of the current drawing before the wipe cuts them into runs. A hidden matched partner follows the
visible line through the handover. An unrelated stroke that only fades in later is excluded. At the
ends of Timing, the lane places the hidden partner under the pen while retaining the exact visible
key drawing. Reproject applies to the drawing’s own ink. Local marks are addressed separately.

`DrawingCorrection` records only the lines that moved. Each carries its source and stroke or fill
identifier, plus offsets along it, one per pen sample. A piece left by an eraser cut or a lasso
cut is addressed by its own samples, and once bent draws them rather than its parent's dab walk, as
the engine draws a piece it moves, so the bend holds at every Timing. A translation needs one offset. Extra points are kept where a
straight interpolation would err by over 1/32 canvas point in either direction. Another bend replaces
the affected line’s total offset. The renderer places the line at the current Timing and along any
Path before applying the offsets. The document stores no rig, brush trail or extra frame image.

A surviving line follows its identifier. Duplicate identifiers within a reference are ambiguous and
are left alone. A redrawn stroke can follow a distinctive curve of the same colour, in either pen
direction. Compare seven samples relative to their centre, within 3.5% of the curve length. Require a
unique match both before and after the redraw. Dots, straight marks and ambiguous curves never
follow a replacement. A fresh line through the old position has no correction by position alone.

Only the changed curves need a shape search. Group candidates by colour and by how far their
samples reach horizontally and vertically from the centre. A match in either pen direction can
differ in either distance by at most the sample tolerance. Search adjacent bins too. If more than
128 candidates reach the same search area, skip that match. A drawing can have thousands of
other curves of that colour. The span holds only the resolved positions of the last correction for
Timing. Replacing either drawing discards them. The active Puppet tool also remembers which of
its affected lines were distinctive for the duration of the bend.

Current recipes require geometry version 2 and a valid correction. A recipe the previous build wrote
(version 1, no correction) is read as the same recipe with none, in the one place recipes are decoded
(`ProjectRecipeMetadata.recipe`), so opening, checking and restoring all accept it and a package is
never taken for damaged because of its format, whenever it arrives. Nothing is converted at launch:
the file changes only when the scene is next saved, and Backups and Trash keep the previous build's
bytes, so that build put back can still open them. The launch repair leaves alone a package the
filesystem will not read yet (`ProjectFileTree.refusesRead`). `InbetweenWarpLogicTests`,
`DrawingCorrectionUpgradeLogicTests`, `InbetweenPuppetDoorsUITests`
and `InbetweenWarpUITests` exercise the saved result, redo, handover, guide, redraw, cold reopen,
the repair and Convert to Drawing. Puppet on an in-between is put down when the artist leaves its
drawing, and a save waits for Done's settled bend (`InbetweenPuppetDoorsUITests`).

### 4.4 How scrub stays near real time (SCHEDULER.md)

- **Generate** runs off main as one cancellable job (SCHEDULER rule: stale work is cancelled; a touch
  outranks it). Pressing Generate twice or editing a key cancels the running job. Main never waits:
  until the job lands, the in-between shows the nearer key at reduced opacity (today's "not yet"
  answer, `evaluate` returning nil).
- **Scrub** is evaluation only: one back-substitution through a factorisation built at Generate, then a few multiply-adds per stroke sample. No matching, no factorising, no embedding at
  scrub time. That is the `ScrubSession` item 24 asked for, falling out of the design rather than added.
- The baker (RENDER.md) renders in-betweens in the background as today; nothing changes there.

## 5. Cost

**Scrub.** One back-substitution over the matched samples (a few hundred vertices; the factorisation
is built once at Generate), then a few multiply-adds per stroke point. MEASURED on the Mac: 0.13 ms
at 10 strokes, 0.30 ms at 100, **2.0 ms at 1000** (78,000 points), against today's 1.7 / 6.2 / 58 ms.
iPad 9 INFERRED: ×1.3 (PERFORMANCE.md §1, the paired device-against-simulator ratio) to ×2 (a
pessimistic allowance, because that ratio was measured on compositing and this is single-threaded
scalar code), so **~2.6–4.0 ms per step at 1000 strokes**, inside a 16.7 ms frame with room for drawing.
Scrub cost is linear in points and does not depend on how the strokes overlap.

**Generate.** MEASURED on the Mac: 15 / 43 / **295 ms** at 10 / 100 / 1000 strokes, against today's
26 / 910 / 10,203 ms. iPad 9 INFERRED at the same ×1.3–2: **~0.4–0.6 s at 1000 strokes**, ~55–85 ms
at 100. Of the 295 ms, ~264 ms is reading strokes (grouping them into lines, then hanging every point
on its line). That is linear in points and splits by stroke across cores; the A13's fan-out gains
only ~1.4× (PERFORMANCE.md §10, MEASURED). Matching and solving take ~19 ms whatever the stroke count,
because they work on lines. Generate runs off main as one cancellable job (§4.4), so even the
iPad's half second never blocks a touch.

**As built, Dec 6 (TODO 40, `tmp/dec6-gen`).** By R8 the built engine took 7.3 s at 1,000 strokes a key: line
matching scored every same-colour pair of lines (522k candidates a round at 1,000), partner trades re-scanned every
pair each round, and the rigid graph sorted every sample against every other. Now matching scores a pair only when
its cheapest-first order reaches it — a lower bound on each pair's cost from boxes (the prior's reach of an A line
against a C line's box) orders them, and a pair is scored only once no scored pair can be cheaper, so the same pairs
are taken in the same order; trades re-check only pairs whose bounds allow a gain; the rigid graph finds its nearest
samples by rings of a grid; round 2's sheets are fitted only when free ink needs them. Results unchanged: same
lines, pieces, pairings and held strokes on 46 scenes, points within 6e-12 px (two runs of the old engine differ by
1e-11, Accelerate's factorisation), and each engine's frame at *t* 0, ¼, ½, ¾, 1 on the six bench scenes is
pixel-identical. MEASURED, Release, iPad 9 simulator on the Mac, wall clock, least of four interleaved readings
under 2–68 % idle: engine build 30 → 17 ms / 494 → 107 ms / **7.6 s → 0.29 s** at 8 / 100 / 1,000 strokes;
Generate through the manager 0.65 → 0.11 s at 100 and **8.2 → 0.29 s** at 1,000; ball 14.1 → 11.9 ms, ball moved
14.8 → 11.7, ball turned 15.1 → 11.8, cube 47.7 → 30.5, arm 15.6 → 12.4, face 29.1 → 23.2; scrub unchanged. iPad 9
INFERRED ×1.3–2: ~0.4–0.6 s at 1,000 strokes. What is left grows about linearly (footprint, lines, carries); the
matcher still compares nearby lines pairwise, so very dense drawing costs it more, bounded by the footprint cap.
`InbetweenEngineLogicTests.testGenerateGrowsNoFasterThanItsStrokes` fails if 400 strokes cost 4× what 100 did
(origin/main 9.4× in Debug, this engine 1.1× Debug, 1.7× Release).

**Memory.** Per stroke point, a carry record (pair index, *u*, *d*, *ext*: 4 numbers); per matched
sample, two points, an angle and a scale; one sparse factorisation of a few hundred vertices. At 1000
strokes that is ~2.5 MB (INFERRED from the counts above), against today's per-group lattices plus two
embedded copies of each key.

## 6. Removal plan: colour groups, grouping code, the old guide strokes

What goes (counts from `grep` on `origin/main` 8d4ebe1b):

| What | Code | Depends on it |
|---|---|---|
| Automatic grouping | `Engine/Deform/MotionGrouping.swift` (381 lines); `registerGroups`, `assign`, `dominantTag`, `tagSeeds`, `motionGroupPalette` in `CanvasManager+Interpolation.swift` | `interpolate(mode:)`, `reregisterInterpolations` |
| Colour groups (document) | `Models/MotionGroup.swift`; `ProjectManifest.motionGroups`; `VectorStroke.motionGroupID` (`VectorLayer.swift:93`, coded at `:621`, `:662`); `motionGroup*`, `setMotionGroup`, `tagMotionGroupsByStrokeColour`, solo/hide/arm in `CanvasManager+Interpolation.swift`; `hiddenMotionGroups` | 19 files mention `MotionGroup`, 18 `motionGroupID`; `SceneRecording` records it; `VectorMerge`/duplicate copy it |
| Group UI | `Views/MotionGroupRow.swift` (187 lines, "Tag by Colour"), the group overlay tint (`motionGroupOverlayImage`) | `InterpolateBar` |
| Per-group lattices | `MotionGroupBinding` (14 files), `InterpolationRecipe.groups`, `groupWarps`/`GroupWarp` in the evaluator | Liquify-at-*t* captures (`LiquifyDeformation` stores group lattice geometry), `planLocalEdit`, canvas resize's lattice conjugation |
| Tier 0 stroke pairing | `ARAPRegistration.StrokeCorrespondence`, `pairings`, `directionScores`, `arcLengthConstraints` | `RegistrationFrame.correspondence` |
| Old guide strokes (the concept stays, rebuilt per §12 R4) | `Models/GuideStroke.swift`, `Engine/GuidePath.swift` (480), `Views/GuideOverlayView.swift` (283), `Views/GuideRow.swift` (173); guide recording/handles/link/duplicate in `CanvasManager+Interpolation.swift` (~250 lines from `recordGuideStroke`); `ProjectManifest.guideStrokes`; `recipe.guideIDs`; `CanvasView` guide overlay (`:219`, `:4305–4350`) | 21 files mention `GuideStroke` |
| Tests | `InterpolationMotionGroupLogicTests` (999 lines), `InterpolationGuideLogicTests` (1,332), parts of `InterpolationModelLogicTests`, `InterpolationWorkflowLogicTests`, `CelContentProviderLogicTests` (identity sweep), `ARAPLogicTests` (tier 0, grouping) | — |

(The `Guide*UITests` files are about drawing guides, a different feature. They do not touch guide strokes and stay.)

**Old documents: no legacy support (owner ruling, Dec 4, §12 R6).** Documents on the iPad were for
testing and are disposable. No migration code: the fields are deleted outright (`motionGroups`,
`guideStrokes`, `motionGroupID`, `groups`, `guideIDs`). `Codable` ignores keys it does not know, so an
old file still opens with its groups and guides gone; nothing is written to carry them over, and no
test guards old files.

**What users lose.** Tag by Colour; per-group solo/hide; per-group timing. What replaces each: lines and
pieces replace groups (no action needed); drawing parts in the same colour in both keys replaces
"this part goes there" (the habit Tag by Colour relied on, now with no tagging step, §12 R3); the new
guides keep path bending and stylus-speed easing per object (§12 R4); per-span easing stays
(`spacing`). Per-part timing without a guide goes (§12 R5).

## 7. Build order

Sizes: S ≈ a day, M ≈ 2–4 days, L ≈ a week (one worker, including tests).

**What TODO 18 changes underneath.** Its branch (`tmp/dec3-s18`, compared with `origin/main` on Dec 4)
reworks `Engine/Scheduling/Job.swift` (a `WorkLedger` per job), `Engine/MemoryBudget.swift` (`admit`
returns a `Grant` held for the work's lifetime) and `CelContentPicture.swift`, and edits
`CanvasManager+Interpolation.swift` (the interpolation drag's hold; `isScrubbingInterpolation` goes)
and `InterpolationGuideLogicTests` / `InterpolationWorkflowLogicTests`. It does not touch
`Engine/Deform/`, `InterpolationEvaluator` or `DerivedCelContent`. So the work splits in two:

*Pure engine code: can be built and merged on main now.* New files only, value types, no scheduler,
memory or UI calls, logic tests only (fast tier, no simulator):

1. **Engine core** (`Engine/Inbetween/`): `InkLines` (strokes → lines → centrelines, colour-aware),
   `LineMatcher` (with the colour constraint and colour prior, R3), `RigidInk` (pieces, graph,
   pinned still lines, factorisation, evaluate at *t*), `StrokeCarrier` (per-sample u/d/ext, held
   strokes, the wipe and staggered fades, place at *t*). Port from the prototype with logic tests on
   the five procedural scenes plus the still torso and coloured face: distance-to-truth ceilings, keys
   exact at *t* = 0 and 1, faint-ink share, still ink unmoved. — **L**
2. **Guide engine** (R4): attachment by geometry, the arc-length and timing curve, the after-solve
   offset, as a pure function of (keys, guide, *t*). The old `GuidePath` arc-length code may be lifted;
   nothing in the app calls the new one yet. — **S**

*Wiring: waits for TODO 18 to merge*, because each step touches files 18 rewrites or the job and
memory APIs it replaces (building on today's APIs would mean redoing the step after 18 lands):

3. **Swap the evaluator behind the seam**: `InterpolationEvaluator.evaluate` returns one display list
   with per-sample opacity instead of forward/backward sets; `DerivedCelContent.identity` gains the
   key versions and drops groups/guides; Generate becomes one cancellable off-main job on 18's
   `Scheduler`/`WorkLedger`, its cache admitted through 18's `MemoryBudget.admit`. — **M**
4. **Removal** (§6): groups, grouping, tier 0, the old guides, their UI and tests (no migration, R6);
   scene recording updated (`SceneRecordingLogicTests` will demand it). Touches
   `CanvasManager+Interpolation.swift` and the interpolation tests 18 edits. — **M**
5. **Local edits** re-based onto the new motion (an edit stroke rides the nearest line's rigid-ink solve).
   Drawing corrections use the same motion as the line they affect (§4.3). Needs step 3. — **M**
6. **Guide tool and overlay** (R4): draw from the object in key A to where it lands, onion skin on,
   stylus timestamps kept; the overlay on the canvas. Built as §12 R4's last bullet says. — **M**
7. *(No Link tool: R3 made the stroke colour the link, so there is nothing to build for it beyond
   step 1.)*
8. **Polish from the owner's iPad test**: wipe window, fade windows, still thresholds. — **S–M**

**The bar (TODO 191, owner Dec 5–6).** `InterpolateBar` is a card on the bottom dock (`DrawingView.bottomDock`,
`bottomDockCard`), not a strip pinned above the timeline: Timing and Path on top, the three commands centred on
Generate, then the reference summary left and Convert to Drawing / Remove Interpolation right. One card on the dock:
a floating piece's Move bar, Select, Add Text, a gradient or a bar raised from the layer options replaces it and
gives it back when it closes; an effect layer's or a stream's bar gives the dock to it. Commit is now **Convert to
Drawing** and the Guide button **Path** (AGENTS.md "Words"); the code and the saved document keep `guide`.

Total ≈ 4–5 weeks of one worker (the Link tool's week is gone). Steps 1–2 can start now, beside 18;
3–6 start when 18 is on main, 3 first.

## 8. Test plan

- **Logic tests** (fast tier): the prototype's five procedural scenes become fixtures (seeded RNG):
  cube, ball, arm, face, thick line. Assertions: distance-to-truth ceilings per scene (from §3, with
  headroom); keys reproduced exactly at *t* = 0 and 1; a straight line never turns more than 90°
  (the 180° flip); 24 overlapping strokes form one line; a ball touching the ground stays two lines;
  unmatched lines' opacity is monotone in *t*; a stroke copied unchanged into key C is drawn unmoved at full strength at every *t*, and a line
  re-sketched in the same place strays under 3 px (§12 R7); strokes of two colours never form one line, a line never
  pairs with a line of another colour, and a one-colour drawing matches exactly as with colour off (§12 R3); at every *t*, no more than ~15 % of visible ink is
  drawn at half strength (opacity 0.15–0.85, the measure in §12 R1); a guided piece's centre lies on
  its guide (snapped) at every *t*, and unguided pieces are unchanged by adding a guide; cost: generate at 1000 strokes under a budget and
  scrub step under a budget (relative to a measured baseline in the same run, per TESTING.md).
- **XCUITest scenes to draw** (gesture-driven, `tools/recording2xcuitest.py` style): (1) a thick line
  of ~20 overlapping strokes, S in key A, C in key C, Generate, scrub; assert the in-between's ink stays
  within a band around the true curve (read via the scene recording). (2) A cube drawn edge by edge
  with re-traced edges, turned in key C, plus a drawn middle key; Generate; assert every edge stays
  within a band of the true edge. (2a) The same cube with no middle key: assert it reads as the shorter
  turn (within a band of the −32° truth) and nothing ghosts. (2b) A face turning, each eye drawn in its own colour in both keys: assert
  each eye lands on its own colour and the eyes never cross. (3) Arm bend at the elbow, torso line static: assert the torso
  does not move and the hand passes outside the chord (it travels an arc). (4) Ball high-left and squashed on a ground line:
  assert the ground does not move. (5) The ball with a guide drawn as an arc over it: assert the ball's
  centre stays near the guide and the ground does not move; draw the same guide slowly at the end and
  assert the ball's spacing closes up towards the ground.
- **Scheduler tests**: a touch during Generate is not delayed (the job yields); editing a key mid-job
  cancels it; scrub never runs matching (instrumented counter).

## 9. Risks

- **Line extraction from very messy sketches** (hatching, scribble fills, lines that branch) can produce
  odd lines. Mitigation: hatching that matches nothing fades, which is acceptable; StrokeAggregator-style
  rules if needed. The prototype only saw procedural sketchiness.
- **Ambiguous motion needs a colour link or a middle key.** The face needed its eyes in two colours;
  the cube is two valid turns and needed a middle key to say which (colours help only partly). If real drawings need these too often, the feature stops being
  "simple". A layout-consistency term in the matcher was tried and broke head turns (§3), so it is not
  the mitigation. Better candidates: more alternatives scored per line (a short list per line instead
  of greedy first-come), and testing on the owner's real recordings before tuning further.
- **Pieces that touch in A but separate in C** (a hand letting go of a ball) ride one piece. Drawing them in
  different colours, or a breakdown key, fixes it.
- **Fills** are not lines. Today fills ride the lattice; in v2 a fill rides the piece whose lines
  enclose it (its outline's motion), and two fills of different colours still cross-fade
  (VECTOR_INTERPOLATION §4 item 10, unchanged).
- **Rotations past 180°** take the short way round, as today (item 2); a breakdown key is the remedy.
- **The prototype's numbers are on a loaded Mac.** Re-measure on the iPad before quoting budgets.

## 10. What the prototype did not settle

- Thresholds (overlap fraction for "same line", matching acceptance) were tuned by eye on five
  procedural scenes. Real drawings from the owner's iPad (scene recordings) should be the next test set.
- The hand-over window and fade shape are taste (§11).
- The "fold" for ink turning out of view (§12 R7 note) is proposed, not prototyped.
- Colour links on the cube pull it the right way but leave top edges overlapping (9.9 px). Only the
  four vertical edges were coloured; colouring every edge was not tried (a middle key is the ruled
  answer there, §12 R3).
- A colour drawn in only one key matches nothing and fades. That is predictable, but an artist who
  changes an eye's colour between keys loses its pairing; the prototype did not test it.
- Fills, and strokes with per-point width or pressure, were not in the test drawings: the prototype's
  strokes are constant-width polylines. Width rides along as a per-point attribute and is not expected
  to change the design.

## 11. Open questions for the owner

None. All six were ruled on Dec 4 (§12). What remains is taste to tune on the iPad (§7 step 8) and
the untested cases in §10.

## 12. Owner's rulings (Dec 4) and what was built for them

**R1 — texture hand-over: "you decide, whatever is best."** Decided: **a wipe for different textures.** Between
40 % and 60 % of the way, such a line swaps from key A's strokes to key C's progressively along
its length (a 3 %-of-the-line soft seam). Three styles were built and measured on the face (eyes
linked by colour) and on the cube's first half, at 30/40/50/60/70 %. The measure is the share of visible ink
drawn at half strength (opacity 0.15–0.85), which is what reads as faint or doubled
([handover_face.png](interpolation-v2/handover_face.png), [handover_cube.png](interpolation-v2/handover_cube.png)):

| At 50 % of the way | Plain cross-fade | **Wipe (chosen)** | Cut at the middle |
|---|---|---|---|
| Face: share of visible ink at half strength | 100 % | **8 %** | 0 % |
| Cube: same | 100 % | **15 %** | 2 % |

(MEASURED. Away from the middle all three are 0–7 % on the face; the cube's 28 % at 30 % is its
side face fading out, R2.) The cross-fade puts every line on screen twice at half strength mid-way:
two textures, each faint, which is the double image the owner described. The cut never does that,
but every line changes texture on the same frame, so scrubbing across the middle makes the whole
drawing jump. The wipe keeps every bit of every line at full strength from one key or the other, and
spreads the change over the 40–60 % frames and along each line. At an ordinary playback spacing only
the frame nearest the middle shows a seam, and sketchy lines hide it. Tunable: the window (40–60 %)
and the seam width.

For a complete open stroke that keeps the same plain round pen, the two drawings can
supply a single stroke throughout the handover. This avoids painting a translucent stroke
twice or leaving an empty segment when the artist reverses pen direction or changes pen
spacing. Generate checks that each line consists of one stroke and that the same
pair of lines covers every sample. The display list uses the motion solver's two traces
after any drawing correction. Over 40–60% it interpolates their positions and pressure
at the union of their arc-length samples. The nearer drawing supplies the direction.
Each original interval contributes its share of elapsed pen time. The key drawings
themselves remain exact. Stamps, textures, a change of pen, multiple strokes on a line
and partial matches retain the texture wipe.

**Drawing order.** An in-between draws both key drawings' elements in one order that keeps each
key's own (`InbetweenSpan.drawOrder`, worked out once by Generate). Whatever is one object in both
keys has one place in it: a stroke or eraser stroke drawn identically in both (R7), a fill drawn
identically in both, and a line drawn as one stroke in each key and matched only to its partner,
whether it hands over whole or by the wipe. So a line stays under both keys' eraser strokes drawn
after it and over both keys' colour drawn before it on every frame, whichever key's trace is showing.
Between two such places key A's other ink comes first and key C's after. Where the keys put two
objects in opposite orders, the largest set that agrees keeps one place each and the rest are drawn
where each key has them, so they change places at the handover. Until Dec 21 the list was all of
key A's elements and then all of key C's: a line handed over at 50 % jumped above key A's erasers
(erased ink came back), key C's colour covered an outline until 50 % and an unchanged eraser stopped
erasing a line that moved.

MEASURED on the bending arm at 1024², over Timing positions 41–59%, the display list
for the five strokes went from 526 separate runs to 95, one per stroke per position.
The source drawing at 100% turns back across itself at the elbow. Its loop emerges
during the handover. The two profiles and Hard Interpolation Test 1 kept the same
visible geometry and opacity at all 101 positions.

**R2 — ink with no partner: "fade for now… at the center both may fade to 50 % naively."** Built: a
**staggered fade.** Key A's unmatched ink fades out over 20–45 % of the way, and key C's fades in over
55–80 %, each with an ease. So no frame shows the outgoing and incoming unmatched ink half-visible
together. Each piece of unmatched ink is half-visible only on the frames inside its own window, never
across the middle. Matched lines never fade at all (R1). Unmatched ink now also moves properly while
it fades: each such stroke rides, as a whole, rigidly with the nearest matched ink, instead of on a
separate lattice. The trade-off: at exactly 50 %, neither the outgoing nor the incoming unmatched ink
shows. For a cube that is right (the side faces are edge-on); for an ear on a turning head, both
ears are briefly absent. The windows are two numbers, for the iPad test (§7 step 8).

**R3 — correcting a wrong pairing: "links is basically color grouping. If two strokes have the same
color they will be linked. Middle keys is a given if you cannot discern the rotation of the cube."**
Built (§4.1 step 4). There is no Link tool. The artist's own stroke colour is the link:
- Strokes of different colours never join into one line, and a line matches only a line of its own
  colour, as a hard rule. A colour present in only one key matches nothing and fades (R2).
- Each colour drawn in both keys also steers the first matching round: its ink centre in A goes to
  its centre in C, and nearby lines follow, as the drags did.
- Colours are never assigned by the engine, never become a motion group, and never carry their own
  timing (R5). A drawing in one colour behaves exactly as with no links.
- For a turn the drawings cannot settle (the cube), the answer is a middle key.

MEASURED ([face.png](interpolation-v2/face.png) row 3, [cube.png](interpolation-v2/cube.png) row 4): the
face with each eye in its own colour in both keys scores **1.4 px** (3.4 without), identical to the
two drags it replaces, and the eyes never cross. The cube with its four vertical edges in four
colours scores 9.9 px against the long turn (drags: 9.6): it turns the long way but some top edges
overlap. A middle key scores 5.3 px. The hand-over sheet's face now uses colour links too. No new data:
the colour is already on every stroke.

**R4 — guide strokes: "should exist, the implementation was just the bad part."** Rebuilt on the new
engine and prototyped on the ball ([guide_ball.png](interpolation-v2/guide_ball.png)):
- *Onion skin (Dec 9):* the timeline shows neighbouring drawings on the current layer using the
  artist’s onion settings. Picking key drawings leaves the neighbours, colours and layer mask unchanged.
- *What the artist draws:* one stroke, in interpolate mode with onion skin on, from the object in key
  A to where it is in key C. It need not start or end exactly on it: its ends snap to the object's
  own start and end positions (the prototype's guide misses the ball's centre by ~10 px at both ends).
- *What it attaches to:* by geometry, when Generate runs. It takes the smallest piece whose outline box
  holds the guide's start (else the nearest piece), plus every piece drawn inside that box. A ball
  takes its highlight with it; a face would take its eyes. Never by stroke ids, so redrawing a key
  keeps the guide working. (The first try attached to the nearest ink, which was the ball's
  highlight, and moved only that.)
- *What it controls:* **the path** (the object's centre follows the guide) and **the easing** (the
  stylus's timestamps: where the pen went slowly, the object lingers). Everything else still comes
  from the keys: the ball still squashes, a limb still bends, a head still turns. Pieces the guide
  does not hold do not move (the ground stays put).
- *How it works:* after the rigid-ink solve at *t*, the guided pieces are moved together so their
  centre sits on the guide at the arc length the pen's timing gives for *t*. That is one offset per
  piece, so scrub cost is unchanged.
- *Result:* the ball follows the arc within 3–4 px of the arc's truth (3.4 px average, the same as
  the unguided ball against the straight truth). The same guide drawn slowing down eases the ball
  into the ground.
- *In the app (step 6)* the Interpolate card keeps **Path** visible on every frame. On an in-between,
  tap Path beside Timing to draw a guide. The previous tool loses its blue highlight. Tap that tool
  once to draw with it again. On an ordinary drawing, Path dims beside the reference count and the
  drawing tool works as usual. Returning to an in-between restores Path unless another tool was picked
  or Interpolate was closed. Tools that do not draw strokes, such as Fill, give way to the pen.
  A guide belongs to the **span** between the two
  key drawings around the playhead. Every in-between in that span follows it
  (`CanvasManager.interpolationGuides`, saved in the manifest, one undo step, in the scene recording).
  The canvas draws the playhead span's guides dashed in teal, a dot where each starts and a ring where it
  lands. **Clear Paths** drops the span's guides; there is no editing a guide in place (redraw it).
  A guide is part of the span's cache key, so drawing or clearing one rebuilds the span off the main
  thread, as a key edit does (0.27–1.0 s on the bench scenes, under 1 ms of it on main); a scrub step
  costs 0.03–0.2 ms more (MEASURED, TODO 40's entry).
- *Not yet:* turning the object to follow the path's direction (a thrown object pointing along its
  arc), and a guide that bends one line rather than moving a whole object. Both are natural options
  on the same mechanism.

**R5 — per-part easing: "no idea" (so decided here, for the simplest and fastest use).** Decided:
**no separate per-part easing. Each span has one easing (`spacing`, as today), and anything that
must ease differently gets a guide (R4), whose pen speed is its easing.** Why:
- It adds no control. A guide is one stroke that already sets path and timing together; a separate
  easing curve per part would be a second tool, a selection step and a curve editor for the same job.
- It keeps one meaning per thing: colour means "these are the same part" (R3), never timing, so
  recolouring a stroke can never change when it moves.
- The common cases are covered: a thrown ball (guide), a part that lags (guide drawn slow at the
  start), everything else (the span's easing).
- It costs nothing at scrub: a guide is one offset per piece.
If the owner's iPad scenes show a part that needs its own timing on its *own* path (no path change),
the smallest addition is a guide drawn along the path the engine already shows, which then only
retimes it. That needs no new tool either.

**R6 — old documents: "no legacy support."** No migration code; groups, the old guides and their
fields are deleted outright (§6).

**R7 — still ink: "if two strokes are in the exact same place in two frames then they shouldn't
move in the interpolation."** Built (§4.1 step 5a), at two strengths:
- *Held strokes.* A stroke copied unchanged from key A into key C (same points, each within 0.5 px)
  is drawn as it is on every frame, at full strength, from key A; its key-C copy is hidden. It is
  never wiped, faded or moved.
- *Pinned lines.* A line re-sketched in the same place is not identical, but its key-A ink lies on its
  key-C line. Such a pair is re-paired over the stretch both keys drew (they rarely end in the same
  place, and pairing them end-to-end made the engine slide the line along itself), then pinned in the
  rigid-ink solve: no move, no turn, no scale, and the rest of the drawing bends around it. Still
  means every matched sample within 2 ink widths or 0.6 % of the drawing's size, whichever is larger.
  Its ink still hands over according to R1.

MEASURED on the arm, whose torso does not move (`interp still`; the stray is how far any visible
torso ink at 10–90 % lies from where either key drew the torso):

| Torso in key C | Stray before R7 | Stray with R7 | What R7 found |
|---|---|---|---|
| Re-sketched in the same place | 10.1 px | **2.9 px** | 1 pinned line |
| Copied from key A | — | **0.5 px**, never below full strength | 2 held strokes, 1 pinned line |

The arm as a whole improved too (6.9 → 4.8 px from the truth, §3). One trade-off: a cube edge that
slides along itself between the keys (the top edge of a turning cube) partly looks still, and the
cube scores 0.3 px worse. Reading still only from position cannot tell "drawn in the same place" from
"moved along itself onto the same place"; the 2-ink-width bar keeps it to lines that truly overlap.

**On "things disappearing behind themselves" (asked Dec 4; proposed, not built).** The engine can
infer some of the 3D. Matched lines already foreshorten: as the cube turns, the front face's
horizontal edges get shorter in the solve, which says that side is turning away. Ink with no partner
that sits next to a line that is foreshortening is very likely a face turning out of view, and ink
that appears next to one that is lengthening is a face turning in. Instead of a plain fade (R2), such
ink can **fold**: squash towards the edge it shares with matched ink, its width going to zero as the
neighbour's foreshortening says it turns edge-on, the way a cube's side face really leaves. Incoming ink
unfolds from its edge. That is a 2.5D reading from the matched motion, with no 3D model and no added
data; it falls back to the fade where no neighbour foreshortens (an ear on a head). It needs the
hinge edge (the matched ink the unmatched ink touches) and a squash direction (across that edge); both
are already in the engine's lines and pieces. A real occlusion order (which surface is in front)
is not inferable from two line drawings without a guess, and is not proposed. Cost to try in the
prototype: ~1 day; it would be an option on R2, not a replacement.

**R8 — rigid first (owner, Dec 5, on step 6's screenshots of the ball): "the ball in the previous and next frame is
enclosed and has a coherent shape. In the inbetween it is all garbled and the outline strokes dont even connect. The
current engine is thus not up to par. It should at least try to be as rigid as possible. If you move the ball from
frame 1 on top of the ball from frame 2 for example, you can easily see how the strokes would transition from one to
the next. Whatever this inbetween is, it is not properly respecting the relative position of the strokes with respect
to one another in both drawings."** So: the engine first registers the two drawings as rigidly as possible (align
key A's shape onto key B's — translation, rotation, scale — before matching), matches strokes in the aligned frame
where their relative positions agree, and moves matched ink as rigid pieces; a closed shape stays closed and its
strokes stay connected at every *t*. The wipe/cross-fade is the last resort for ink with no counterpart after
alignment, never for a shape that only moved. The ball scene (translated, slightly redrawn) is the acceptance test,
at 1024² and at 2048²+ (the closed-outline drop in BUGS.md).

*As built (Dec 5, §4.1 steps 2, 2a, 3):* the garbling had two causes. (1) `InkLines` cut a closed outline at a sharp
turn measured across the outline's width; at 2048² a hand-drawn ball's turns all read sharp, so it became a short open
line whose partner could not be found and both copies faded out mid-way — the 2048 drop. The cut now reads the line's
course (PCA over a window along it). (2) Lines were matched in the whole drawing's frame, so a piece that moved against
the rest (the ball over a still ground) was paired with whatever ink lay near its old place. Now each piece is laid
onto key C first (`PieceAlignment`: translation, then a turn only on evidence), pieces inside one piece choose their
landings together so features keep their sides, and lines are matched in that aligned frame with scale-free shape;
a partial match that leaves a corner open costs more, and pair and free-line trades undo greedy crossings. Acceptance
(`InbetweenRigidLogicTests`, 1024², 1536² and 2048², *t* ¼ ½ ¾): the ball's outline gap < 6° (origin/main: gone at ½ at 2048
and for the moved-and-turned ball at 1024), a ball that only moved within 15 % of round and never faint, bending no
more by *t* than its share of the keys' difference, the turned ball aligned turned within 0.15 rad, the eyes on their
sides (origin/main crossed them, +94 → −56 px), the cube's edges matched whole with every end within 1 % of the canvas
of other ink at ½ (origin/main 2.7 %). The sketchy fixture cube scores 12.8 px against 11.7 (two top edges
swap on a 0.05 cost difference).

On the bending arm, the scale-free shape comparison magnified tiny differences in the pen wobble.
At 1024 and 1536 two nearly straight marks traded partners and the hand lost a finger halfway through
the turn. `LineMatcher` now checks each drawing for similar neighbouring marks of one colour.
Both lines must follow their straight chords to within one footprint cell, with each pair of ends
closer together than the length of the shorter line. When matching such marks in both drawings,
position, length and turn decide the match. A solitary line still uses its shape. The drawn curves
keep their wobble and colour links can still make lines cross. MEASURED across 101 Timing positions, the
smallest signed gap between visible fingertips went from −12 to 38 px at 1024 and −20 to 58 px at
1536. It stayed at 75 px at 2048. A negative gap means the tips crossed.

A pen can start or end beyond the smoothed centreline. When judging a partial match,
`LineMatcher` checks a single stroke's actual footprint at each end, and charges for
losing a stationary tip as it does for a corner. `RigidInk` keeps coincident endpoints
in the stationary stretch. This keeps the wrist close to the hand without closing the
space the artist left between separate marks.
On the 1024² arm the two drawings leave 8.8 and 6.8 px between the wrist and the
nearest finger base. MEASURED across all 101 positions, the gap stayed between 6.8
and 8.8 px. Previously the tip disappeared at nine positions and at 50% the gap
measured 27.9 px.

Cost (MEASURED Dec 6, `InbetweenScrubBench`, iPad simulator on the Mac, Release, best of two passes, origin/main's
engine → R8): engine build ball 10.4 → 14.2 ms, ball moved 10.9 → 14.7, ball turned 10.3 → 15.0, cube 35.4 → 47.3,
arm 10.1 → 15.1, face 19.0 → 28.1 (1.33–1.50×); 100 strokes a key 428 → 485 ms, 1,000 strokes 6.4 → 7.3 s (1.13×). (Since made faster with identical results: §5, "As built, Dec 6".)
A scrub step is unchanged: engine frame 0.03–0.08 ms, mint on main 0.012–0.019 ms (0.013–0.015 before). In Debug
the fit is relatively dearer (ball 337 → 686 ms). The fit's cost is the rough turn scan (`turnSteps`).


### Dense local detail (Dec 19, TODO 40)

A small change between adjacent drawings can be invisible at the scale of the line grid. In the owner's
first Dec 9 drawing, four hair strokes rotate together by less than a degree. They group as one line in A
and two in C. The unmatched edge stole the mouth. In the second drawing, the grid joined chin, lips and
teeth into one line. Forcing that branch through one centreline turned straight edges into zigzags.

For a single ink colour, `CurveRegistration` first looks for longer curves that have kept their shape.
It compares nine equally spaced points along each curve, in either direction, after a least-squares
translation, rotation and scale. Neighbouring curves vote for similar movement, considering the six
best candidates per curve. This separates nearby parallel lines during a turn. A much larger movement
without support needs a precise fit and two free tips on each drawing. Such a mark can move on its own
without pulling the rest of the drawing along with it.
At most 128 distinct curve centres per drawing and 80 matches inform the fit. Six independent lines must
match in each drawing, with at least four-fifths of the ink within six footprint cells of that evidence.
Larger changes without that support and drawings with colour links use the piece matcher (§4.1).

For nearby drawings that pass this check the engine fits a similarity at each occupied grid corner,
weighting nearby landmarks more and discounting disagreements twice. A correction pulls across a
nearby line running the same way. Neighbouring points share this correction so teeth, lips and the corner
where they meet move together. A paired curve can also move across its partner at the same fraction
of its length. Tapering this correction at the tips keeps junctions together. Each drawing now predicts the
middle pose. The two predictions can disagree by several pixels, so Generate reconciles the
outlines before storing the destinations. Within 1½ grid cells it looks for parallel ink and
measures the gap perpendicular to it. Nearer matches count more, and strokes within two cells
share the correction. Each drawing covers half its predicted gap at the midpoint, keeping
both ends of the animation exact. The wipe uses the midpoint of that motion, with a small
overlap at the seam for unequal pen spacing. Marks with less than half their samples near ink fade
as a whole, and identical strokes stay held.

A new row of teeth can lie directly over an existing lip line. In that case distance alone mistakes
all the teeth for the lip. Near the interior of a longer matched curve, Generate compares the
short marks on the two predicted drawings within four cells. A stroke up to four cells long
counts as short. Dots and retraces do not get separate votes. At least 2½ nearby votes, with
at least 2½ times the support in the other drawing and no close counterpart, identify extra ink.
Those marks use the staggered fade (§12 R2). This leaves the long contour visible throughout.

Two long strokes can meet at a point of hair in just one drawing. Most pen samples on
each side can still sit near other ink. To recognize the new point, Generate checks the
two predicted middle poses. The ends of two unmatched strokes must meet within a cell,
more than four cells from any opposing ink. Each stroke must be longer than four cells,
with fewer than half of nine evenly spaced samples close to opposing ink (within one cell).
The first quarter of each side gives its direction. A turn greater than 45° in either pen
direction distinguishes a corner from a retrace or continuation. Both sides use the
staggered fade together.

MEASURED on Hard Interpolation Test 1 at 101 Timing positions in each direction, the
largest opacity change in one step at either of two such points fell from 100 to 6
percentage points. Every stroke position was unchanged, as was opacity everywhere
else, including both profile drawings.

A long stroke with one end on existing ink can cross a second contour on its way to a
free tip. A sideways wipe can reveal that entire stroke at once. For an unmatched stroke
with the same length and coverage checks, Generate looks for a transverse contact at
one end and a second one more than four cells away. It samples the arc one cell at a
time and uses the same 45° test. The wipe spreads from the farthest such crossing
along the stroke in both directions. Each tip keeps its original timing. Whole-stroke
fades still take precedence.

On the turn, this lets the strand above the eye appear from the upper outline. At half
strength or more, the largest length change in a single Timing step fell from 204 to
36 px forward and 207 to 41 px backward. Checking all 101 positions in each direction
on each of the three drawings, only that stroke's opacity changed. Isolated marks at
the cheek and neck can still change abruptly.
Generate computes all destinations off main. A slider tick interpolates cached points and applies guide offsets.

The two key drawings do not settle which tiny hatch mark turns into which. Where a feature is redrawn
differently, the change of texture can still be visible during the wipe. `InbetweenOwnerScenesLogicTests`
checks visible ink in both directions against traced curves on the original drawings, including individual
hair edges, the lower lip drawn backwards in the second drawing, and the collar during the wipe.
Across the 40–60% handover the test follows both lips, a shared tooth and the far eyelid at
every percentage point, checking the visible edges including both copies at the seam.
On Hard Interpolation Test 1, it follows the pupils, brow, nose, jaw, cheek, hair and neck across 101
slider positions. The UI test checks the new strand on the generated midpoint and
above the eyebrow on the way down. After a continuous drag it checks the bridge
of the nose near the middle.
