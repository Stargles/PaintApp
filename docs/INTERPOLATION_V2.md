# Interpolation v2 — why today's engine fails, and what replaces it

TODO 40, step 1: research and prototypes only. **No app code changes. The owner decides before any code.**
Prototype code, contact sheets and timing logs: `~/PaintWork/dec4-interp-research/` (outside the repo;
all five sheets are copied to [docs/interpolation-v2/](interpolation-v2/), 2.0 MB; the cube's is scaled down).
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
  no guide strokes. Your second point is in it too: the lines' positions *relative to each other* are
  held rigid while things move (§4.1 step 6), so parts do not drift apart on the way. (It cannot, on its
  own, tell which eye became which; see the next point.)
- **What it can't guess.** Some motion is truly ambiguous from two drawings. **Your cube is the clearest
  case: a cube looks the same every 90°, so "turned 58° one way" and "turned 32° the other way" end on
  the very same key C.** Left alone, the engine picks the shorter turn and draws it cleanly (2.5 px from
  that turn; today's engine is 6.4 px from it). It is a correct reading of your two drawings, just not
  the one you meant. **A drawn middle key says which way: 4.8 px from the long turn, clean on every
  frame.** For a head turn, where each eye moves about as far as the gap between the eyes, **two links**
  (one quick drag from a line in key A to the line it becomes in key C) fixed it: 3.4 → 1.4 px, the
  best result of anything. Links push the cube the long way too, but untidily (9.0 px). Today's
  engine is no better on either; it hides the wrong guess under a see-through double image.
- **Speed.** Scrubbing only moves points the engine has already worked out: 1.7 ms a step at 1000
  strokes on the Mac against today's 57 ms (MEASURED, §5). Generating at 1000 strokes takes 0.27 s on
  the Mac against today's 10.2 s (MEASURED), roughly 0.35–0.55 s on the iPad 9 (INFERRED), off the
  main thread and cancellable. Matching does not grow with stroke count at all; only reading the
  strokes does.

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

Each sheet's rows: today's engine (key A tinted with the colour groups it made), L, L with links or a
middle key where tested, B, C.

**Average distance from the truth, px** (over the four in-betweens; MEASURED, `sheets/scores.tsv`):

| Scene | Today | **L** | L + 2 links | L + a drawn middle key | B: one sheet | C: shape blend |
|---|---|---|---|---|---|---|
| thick | 4.3 | **2.4** | — | — | 6.7 | 15.4 |
| arm | 7.1 | **6.9** | — | — | 7.4 | 19.1 |
| ball | **2.6** | 3.4 | — | — | 29.7 | 26.5 |
| face | 3.1 | 3.4 | **1.4** | — | 4.8 | 4.5 |
| cube (the 58° turn) | 8.9 | 11.5 | 9.0 | **4.8** | 7.1 | 12.6 |
| cube, against the shorter 32° turn | 6.4 | **2.5** | 13.5 | 1.6 (a middle key drawn for that turn) | 7.6 | 11.5 |

**Reading the pictures honestly:**

- **The number flatters today's engine; look at the pictures.** The score weighs see-through ink by its
  opacity, so today's two half-transparent copies straddling the truth average out to a decent number.
  On the sheets, today draws a straight arm and a bent arm at once ([arm.png](interpolation-v2/arm.png)),
  two balls with the highlight left behind in mid-air ([ball.png](interpolation-v2/ball.png)), doubled
  eyes, and a thick line in 11 fragments. L draws one solid drawing on every frame, in all five scenes.
- **Thick line: L is clearly best** (2.4 vs 4.3). It stays one thick, sketchy line and slides into the C.
- **Arm: equal by number, not by eye.** L swings the forearm round as one rigid piece; today cross-fades.
  L's path is a little off the truth's (it spreads the turn over the whole arm rather than exactly at
  the elbow). Holding the arm's layout rigid against the still torso, the owner's second point, cost
  ~1 px here (6.2 → 6.9) and was kept: it is what stops parts drifting apart elsewhere.
- **Ball: both fine** (2.6 vs 3.4). L keeps the highlight on the ball and the ground still.
- **Face: needs links.** Without them L swaps the eyes mid-way: each eye moves about as far as the gap
  between them, which two drawings cannot settle. Two links (one per eye) give 1.4 px, the best result
  in the study.
- **Cube: two right answers, and the engine takes the shorter.** A cube looks the same every 90°, so
  key A turned +58° and key A turned −32° are the *same* key C drawing. L reads it as the −32° turn: in
  its frames every edge slides the short way, faces foreshorten correctly and nothing ghosts (2.5 px
  from that turn, sheet row 3; today 6.4). Against the +58° turn the scene was built with, the same
  frames score 11.5. So the cube was never a foreshortening problem: once the lines are paired the way
  the artist meant, the motion is right (1.6 px with a middle key drawn for the short turn, 4.8 px with
  one drawn for the long turn, clean on every frame). It is a "which way did it turn" problem, and only
  the artist knows. A middle key answers it cleanly. Two links answer it untidily (9.0 px: they pull
  the cube the long way, but some top edges still overlap).
- **Tried and dropped: a layout term in the *matcher*** ("neighbouring lines must move alike" when
  deciding what matches what). It helped the cube with a middle key (6.3 → 5.3) and broke the face
  (3.4 → 7.4): a head turn is not a rigid motion on paper, so the term prefers "the features stay put".
  Layout rigidity therefore lives in the motion solve (step 6), where it is right, and not in matching.
  (`LAYOUT_LAMBDA` in the prototype re-enables it.)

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
   while the links pulled the other way (links on the cube 13.1 → 9.0).

Tried and dropped in this pass: **cutting strokes at sharp corners** (arm 7.0 → 10.0, face 3.4 → 4.9,
cube unchanged; `CORNERS=1`), and **a search over whole-drawing motion guesses** scored by unexplained
ink plus distortion from one affine motion (no change on the cube, face 3.4 → 3.8; `GUESSES=1`). The
orchestrator suggested **affine/polar or homography motion** to make the cube foreshorten. It was not
built: the short-turn row shows L already foreshortens the cube correctly once the lines are paired
the intended way, so the failure was in pairing, not in the motion model.

**Timings** — MEASURED on the 8-core M1 Pro, Release (`-O`), single thread, best of 3; the Mac was
loaded by other sessions (load average 25–37 during the final run; an earlier run at load 5–20 gave
the same figures within 5 %), so these are upper bounds. "Arm drawn with N
strokes" per key, ~30–60 samples a stroke. Generate = everything done once when Generate is pressed.
Scrub = computing every stroke's points at a new *t* (what a slider tick costs before drawing; drawing
the strokes is the app's ordinary renderer and is the same for every candidate).

| Strokes per key | Points (both keys) | Today: generate | Today: scrub step | B: generate | B: scrub | **L: generate** | **L: scrub step** | C: generate | C: scrub |
|---|---|---|---|---|---|---|---|---|---|
| 10 | 507 | 27 ms | 1.8 ms | 84 ms | 0.10 ms | **15 ms** | **0.13 ms** | 4 ms | 0.04 ms |
| 100 | 7,922 | 918 ms | 6.4 ms | 312 ms | 0.14 ms | **42 ms** | **0.22 ms** | 5 ms | 0.09 ms |
| 1000 | 78,025 | 10,180 ms | 57 ms | 482 ms | 0.57 ms | **271 ms** | **1.7 ms** | 17 ms | 0.11 ms |

(`~/PaintWork/dec4-interp-research/timings.txt`. Today's scrub rebuilds the interpolator on every
tick, as shipped. Today made 7, 12 and 12 groups. C is fast and draws nothing useful, so it is not a
contender. All MEASURED.)

**Where L's generate time goes at 1000 strokes** (MEASURED, end of `timings.txt`): strokes → lines
107 ms, strokes onto lines 150 ms, footprints 10 ms; matching and fitting 16 ms, pieces 1 ms, the
rigid-ink factorisation 1.6 ms. The last three depend on the number of *lines* (5 here), not strokes. The first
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
   into a smooth centreline (`orderLine`).
3. **Match lines between keys.** Every A line against every C line, whole-to-whole and
   shorter-against-a-stretch-of-the-longer (so one line can become two, and part of a line can have no
   partner), both directions, every start point for loops. Cost = position (after a prior) + shape
   (rigid per half, plus a price for bending at one joint: the owner's "cost for how much they warp") +
   length + a small "didn't spin" term that settles the end-for-end tie a straight line has (the 180°
   flips) + a price for turning away from the direction the prior predicts (a straight edge matches
   any straight edge on shape alone). Greedy cheapest-first with coverage bookkeeping. Two rounds: the second uses each piece's
   fitted motion as the prior (`matchLines`).
4. **Links (artist hints), optional.** A link is a pair of points: one on ink in A, one on ink in C.
   Any candidate stretch passing through both becomes nearly free, and the links also steer the first
   round's prior for the lines around them. Two links fixed the face; on the cube they help only partly (§3).
5. **Pieces.** Lines that touch in key A form a piece (the ball, the ground, the arm). Each piece moves
   on its own, which is what today's groups were for, found by geometry instead of by motion noise.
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
   of crumpling (arm: 13.4 px under a lattice → 6.2 px per piece → 7.0 px with the layout held).**
7. **Strokes ride lines.** Every stroke sample stores which matched stretch it is on, how far along
   (*u*), how far across (*d*), and how far past the end (*ext*, for overshoots). At *t* the sample is
   placed at the stretch's point *u*, *d* along its normal. A's strokes and C's strokes land on the
   same moving line, so there is no ghost. Opacity hands over from A's strokes to C's around the middle
   (proto: 35–65 % of the way; an open question, §11). Ink with no partner fades: A's out by the
   middle, C's in after it, since its path is only a guess.

### 4.2 Why this one

- **It works on the unit artists actually draw in.** A line is what the artist meant; strokes are how
  they happened to draw it. Matching lines makes stroke count, order, direction and overlap irrelevant.
- **It fixes all five causes in §1**: no motion-noise grouping (pieces are by touch), no stroke
  pairing, no nearest-ink pulls, no cross-fade ghost, no sheet over the empty page.
- **Unmatched ink has an honest answer**, fading, which is what the frite paper recommends (VECTOR_INTERPOLATION §3).
- **Correction is one gesture** (a link) or an ordinary drawn key, instead of colour tagging plus guide
  strokes.
- **Cost depends on ink, not strokes** (§5): matching is over lines (tens), the solve is over matched
  samples (hundreds), and only reading the strokes is linear in stroke count.

### 4.3 What an in-between stores (the data model)

Owner ruling (Dec 4): edits like Liquify must never add data to a scene, only move things. This
engine needs nothing new in the scene:

- **An in-between cel stores what it stores today: its recipe** (references, *t*, spacing) and no ink.
  It is derived on every read, as now (`DerivedCelContent`).
- **Lines, matches, pieces and per-sample (u, d, ext) are a cache**, computed from the two keys and
  thrown away when either key changes. They are never saved as document truth and nothing in the
  document refers to them, so redrawing a key can never leave a stale pairing behind (the constraint
  VECTOR_INTERPOLATION §4 item 36 asked to keep: nothing records "stroke X pairs with stroke Y").
  Optionally persisted beside the recipe with a content fingerprint, purely to skip recomputing on
  open.
- **Links are the only authored data**: a list of point pairs (`[(CGPoint inA, CGPoint inC)]`) on the
  span's recipe, in canvas space, never stroke ids, so they survive any redraw that keeps the ink
  roughly in place. They add no ink.
- **Removed from the recipe**: `groups: [MotionGroupBinding]` (per-group lattices), `guideIDs`, and the
  per-group `spacing` override. The document loses `motionGroups` and `guideStrokes`; strokes lose
  `motionGroupID` (§6).
- **Kept**: `spacing` (the frame's easing), `localEdits` (drawing at an in-between: an edit stroke is
  carried by the nearest line's motion, as it is carried by the lattice today), `deformations`
  (Liquify at *t*; re-based from group lattices onto the piece motion, §6), Commit, and Reproject (the
  drawn cel's lines are matched to key A's lines and ride their motion, instead of being registered
  through a lattice).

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
at 10 strokes, 0.22 ms at 100, **1.7 ms at 1000** (78,000 points), against today's 1.8 / 6.4 / 57 ms.
iPad 9 INFERRED: ×1.3 (PERFORMANCE.md §1, the paired device-against-simulator ratio) to ×2 (a
pessimistic allowance, because that ratio was measured on compositing and this is single-threaded
scalar code), so **~2.2–3.4 ms per step at 1000 strokes**, inside a 16.7 ms frame with room for drawing.
Scrub cost is linear in points and does not depend on how the strokes overlap.

**Generate.** MEASURED on the Mac: 15 / 42 / **271 ms** at 10 / 100 / 1000 strokes, against today's
27 / 918 / 10,180 ms. iPad 9 INFERRED at the same ×1.3–2: **~0.35–0.55 s at 1000 strokes**, ~60–90 ms
at 100. Of the 271 ms, ~257 ms is reading strokes (grouping them into lines, then hanging every point
on its line). That is linear in points and splits by stroke across cores; the A13's fan-out gains
only ~1.4× (PERFORMANCE.md §10, MEASURED). Matching and solving take ~17 ms whatever the stroke count,
because they work on lines. Generate runs off main as one cancellable job (§4.4), so even the
iPad's half second never blocks a touch.

**Memory.** Per stroke point, a carry record (pair index, *u*, *d*, *ext*: 4 numbers); per matched
sample, two points, an angle and a scale; one sparse factorisation of a few hundred vertices. At 1000
strokes that is ~2.5 MB (INFERRED from the counts above), against today's per-group lattices plus two
embedded copies of each key.

## 6. Removal plan: colour groups, grouping code, guide strokes

What goes (counts from `grep` on `origin/main` 8d4ebe1b):

| What | Code | Depends on it |
|---|---|---|
| Automatic grouping | `Engine/Deform/MotionGrouping.swift` (381 lines); `registerGroups`, `assign`, `dominantTag`, `tagSeeds`, `motionGroupPalette` in `CanvasManager+Interpolation.swift` | `interpolate(mode:)`, `reregisterInterpolations` |
| Colour groups (document) | `Models/MotionGroup.swift`; `ProjectManifest.motionGroups`; `VectorStroke.motionGroupID` (`VectorLayer.swift:93`, coded at `:621`, `:662`); `motionGroup*`, `setMotionGroup`, `tagMotionGroupsByStrokeColour`, solo/hide/arm in `CanvasManager+Interpolation.swift`; `hiddenMotionGroups` | 19 files mention `MotionGroup`, 18 `motionGroupID`; `SceneRecording` records it; `VectorMerge`/duplicate copy it |
| Group UI | `Views/MotionGroupRow.swift` (187 lines, "Tag by Colour"), the group overlay tint (`motionGroupOverlayImage`) | `InterpolateBar` |
| Per-group lattices | `MotionGroupBinding` (14 files), `InterpolationRecipe.groups`, `groupWarps`/`GroupWarp` in the evaluator | Liquify-at-*t* captures (`LiquifyDeformation` stores group lattice geometry), `planLocalEdit`, canvas resize's lattice conjugation |
| Tier 0 stroke pairing | `ARAPRegistration.StrokeCorrespondence`, `pairings`, `directionScores`, `arcLengthConstraints` | `RegistrationFrame.correspondence` |
| Guide strokes | `Models/GuideStroke.swift`, `Engine/GuidePath.swift` (480), `Views/GuideOverlayView.swift` (283), `Views/GuideRow.swift` (173); guide recording/handles/link/duplicate in `CanvasManager+Interpolation.swift` (~250 lines from `recordGuideStroke`); `ProjectManifest.guideStrokes`; `recipe.guideIDs`; `CanvasView` guide overlay (`:219`, `:4305–4350`) | 21 files mention `GuideStroke` |
| Tests | `InterpolationMotionGroupLogicTests` (999 lines), `InterpolationGuideLogicTests` (1,332), parts of `InterpolationModelLogicTests`, `InterpolationWorkflowLogicTests`, `CelContentProviderLogicTests` (identity sweep), `ARAPLogicTests` (tier 0, grouping) | — |

(The `Guide*UITests` files are about drawing guides, a different feature. They do not touch guide strokes and stay.)

**Old documents.** Decoding stays tolerant: `ProjectManifest` already decodes `motionGroups` and
`guideStrokes` with `decodeArrayOrEmpty` and `VectorStroke.motionGroupID` with `decodeIfPresent`, so
removal means *stop reading and stop writing* them: an old file opens, its groups and guides are
dropped silently, and its in-betweens regenerate under the new engine on first view (their recipe's
references and *t* survive). Never fail to open a file because it has groups.

**What users lose.** Tag by Colour; per-group solo/hide; per-group timing; guide strokes' path bending
and stylus-speed easing. What replaces each: lines and pieces replace groups (no action needed); links
replace "this part goes there"; a **breakdown key** (an extra drawn key; the recipe already allows
more than two references) replaces a guide's path, which is how animators set arcs anyway; per-span
easing stays (`spacing`). Per-part timing is an open question (§11).

## 7. Build order

Sizes: S ≈ a day, M ≈ 2–4 days, L ≈ a week (one worker, including tests).

1. **Engine core, app-type-free** (`Engine/Inbetween/`): `InkLines` (strokes → lines → centrelines),
   `LineMatcher` (with links), `RigidInk` (pieces, graph, factorisation, evaluate at *t*),
   `StrokeCarrier` (per-sample u/d/ext, place at *t*). Port from the prototype with logic tests on
   the five procedural scenes, asserting distance-to-truth ceilings and "no ink further than X from
   the truth". — **L**
2. **Swap the evaluator behind the seam**: `InterpolationEvaluator.evaluate` returns one display list
   with per-sample opacity instead of forward/backward sets; `DerivedCelContent.identity` gains the
   key versions and links and drops groups/guides; Generate runs as a cancellable off-main job. — **M**
3. **Removal** (§6): groups, grouping, tier 0, guides, their UI and tests; tolerant decoding; scene
   recording updated (`SceneRecordingLogicTests` will demand it). — **M**
4. **Links UI**: in interpolate mode with onion skin on, a "Link" tool: press on ink in A, release on ink
   in C; a link draws as a thin line between the two; tap to delete. Re-matching runs off main. — **M**
5. **Local edits and Liquify at *t*** re-based onto the new motion (fact 8's capture becomes a capture of
   the piece's rigid-ink solve). — **M**
6. **Polish from the owner's iPad test**: hand-over style, fade style, thresholds. — **S–M**

Total ≈ 4–5 weeks of one worker. Step 1 can start alone; 2 and 3 need 1.

## 8. Test plan

- **Logic tests** (fast tier): the prototype's five procedural scenes become fixtures (seeded RNG):
  cube, ball, arm, face, thick line. Assertions: distance-to-truth ceilings per scene (from §3, with
  headroom); keys reproduced exactly at *t* = 0 and 1; a straight line never turns more than 90°
  (the 180° flip); 24 overlapping strokes form one line; a ball touching the ground stays two lines;
  unmatched lines' opacity is monotone in *t*; cost: generate at 1000 strokes under a budget and
  scrub step under a budget (relative to a measured baseline in the same run, per TESTING.md).
- **XCUITest scenes to draw** (gesture-driven, `tools/recording2xcuitest.py` style): (1) a thick line
  of ~20 overlapping strokes, S in key A, C in key C, Generate, scrub; assert the in-between's ink stays
  within a band around the true curve (read via the scene recording). (2) A cube drawn edge by edge
  with re-traced edges, turned in key C, plus a drawn middle key; Generate; assert every edge stays
  within a band of the true edge. (2a) The same cube with no middle key: assert it reads as the shorter
  turn (within a band of the −32° truth) and nothing ghosts. (2b) A face turning, two links on the eyes: assert the linked eyes
  land where linked and never cross. (3) Arm bend at the elbow, torso line static: assert the torso
  does not move and the hand passes outside the chord (it travels an arc). (4) Ball high-left and squashed on a ground line:
  assert the ground does not move. (5) Old document with motion groups and guide strokes opens, plays
  and regenerates.
- **Scheduler tests**: a touch during Generate is not delayed (the job yields); editing a key mid-job
  cancels it; scrub never runs matching (instrumented counter).

## 9. Risks

- **Line extraction from very messy sketches** (hatching, scribble fills, lines that branch) can produce
  odd lines. Mitigation: hatching that matches nothing fades, which is acceptable; StrokeAggregator-style
  rules if needed. The prototype only saw procedural sketchiness.
- **Ambiguous motion needs a link or a middle key.** The face needed two links; the cube is two valid
  turns and needed a middle key to say which (links help only partly). If real drawings need these too often, the feature stops being
  "simple". A layout-consistency term in the matcher was tried and broke head turns (§3), so it is not
  the mitigation. Better candidates: more alternatives scored per line (a short list per line instead
  of greedy first-come), and testing on the owner's real recordings before tuning further.
- **Pieces that touch in A but separate in C** (a hand letting go of a ball) ride one piece. A link or
  a breakdown key fixes it.
- **Fills** are not lines. Today fills ride the lattice; in v2 a fill rides the piece whose lines
  enclose it (its outline's motion), and two fills of different colours still cross-fade
  (VECTOR_INTERPOLATION §4 item 10, unchanged).
- **Rotations past 180°** take the short way round, as today (item 2); a breakdown key is the remedy.
- **The prototype's numbers are on a loaded Mac.** Re-measure on the iPad before quoting budgets.

## 10. What the prototype did not settle

- Thresholds (overlap fraction for "same line", matching acceptance) were tuned by eye on five
  procedural scenes. Real drawings from the owner's iPad (scene recordings) should be the next test set.
- The hand-over window and fade shape are taste (§11).
- Links on the cube pull it the right way but leave top edges overlapping (9.0 px). Links were only
  tested as two point pairs; a link on every edge that changes partner was not tried.
- Fills, and strokes with per-point width or pressure, were not in the test drawings: the prototype's
  strokes are constant-width polylines. Width rides along as a per-point attribute and is not expected
  to change the design.

## 11. Open questions for the owner

Each choice changes what you see. The first option is the recommendation unless marked.

1. **When a line exists in both keys, how should key A's strokes turn into key C's strokes?**
   (They are already on the same moving line; this is only about which sketch texture shows.)
   - a) Swap around the middle with a short blend (the prototype: 35–65 % of the way). Solid lines
     throughout; the texture changes once.
   - b) A slow dissolve over the whole span. Smooth, but mid-way the line shows both textures at once
     and reads a little lighter.
   - c) Swap stroke by stroke at staggered moments. Looks hand-drawn ("boiling") but busier.
   - d) Keep key A's strokes until the last in-between. One consistent look, with a change at the end.
2. **Ink that has no partner (a cube face turning away, an ear appearing): how should it go?**
   - a) Fade out (or in), as in the pictures.
   - b) Thin out: the line gets narrower until it is gone.
   - c) Retract: the line shortens from one end, like being erased along its length.
   - d) Pop: show it until the middle, then not.
3. **When the engine pairs the wrong lines (the cube, a head turn), how do you correct it?**
   - a) Both: a Link tool for "this line goes there" (with onion skin on, drag from a line in key A to
     the line it becomes in key C), and drawing a middle key for big turns. In the prototype, links
     fixed the face (1.4 px) and a middle key fixed the cube (4.8 px, clean); links on the cube only
     half-worked (9.0 px, edges overlap).
   - b) Links only. Simple, but a big turn like the cube stays untidy.
   - c) Middle keys only: no new tool, but a head turn needs a whole extra drawing to fix two eyes.
   - d) Tap a wrong line in the in-between to make it try its next-best partner.
4. **Guide strokes go. What replaces bending a path (making something travel on an arc)?**
   - a) Nothing new: turns already travel on arcs, and for anything else you draw a breakdown key.
   - b) A curved link: a link drawn as a curve bends that line's path.
   - c) Keep guide strokes for now, outside the new engine (not recommended: you called them below par).
5. **Colour groups could each have their own timing. Should parts of one drawing still be able to ease differently?**
   - a) No: one easing per span between two keys.
   - b) Yes: lasso some lines at an in-between and give them their own easing.
   - c) Later, if real scenes need it.
6. **Old documents with colour groups and guide strokes:**
   - a) Open normally; groups and guides are dropped and the in-betweens regenerate with the new engine.
   - b) Commit every old in-between to plain drawings on open, so nothing changes visually.
   - c) Ask once per document.
