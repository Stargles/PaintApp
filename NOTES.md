# NOTES — tmp/dec21-draworder (worker handoff notes; delete before merge)

## Goal and done-bar
Brief: ENG-1..5 from ~/PaintWork/dec21-review/engine.json. Each red then green with pixel tests (or shown
not to reproduce), mutations proven, owner scenes (3) + bench arm compared before/after in both directions,
covering classes green in Debug, InterpolationOwnerKeysUITests run, INTERPOLATION_V2.md corrected.
Keep gains: paired hair, fringe, separate fingers, continuous arm contour. Don't touch Puppet/Liquify/
saving/repair code or the Timing slider.

## State
Base 4e840494. 42958511 red tests; 9bc95cc2 product fix (ENG-1/2/5 order, ENG-3 lattice); c85e5a48 ENG-1 test
variant (nick at either end of eraser), doc, ENG-4 repro moved to ~/PaintWork/dec21-draworder/eng4-repro.swift.
Red (old product): red.xcresult 4/6 failed (ENG-2,5,3,4), red2 ENG-1 failed (nick filled at 51%).
Green: green.xcresult 396/396 (17 logic classes + 3 UI classes + probe). Probe compare: 41/808 owner frames
differ by 1 level on <=27 px (rounding), arm identical. Release bench builds in build/Rel-{before,after}.
Evidence: ~/PaintWork/dec21-draworder (run.sh <name> <selectors>, probe.swift = temporary owner-scene probe
pasted into InbetweenSeamLogicTests only for the red/green runs, never committed).

## Decisions and why
- ENG-1/2/5 one cause: display list was all A then all C. Fix: `InbetweenSpan.drawOrder`, a merge of both
  keys' orders computed once at Generate; pairs that are one object in both keys (held strokes, still
  fills, one-stroke lines matched only to each other = `Engine.counterparts()`) take one place (A and C
  entries adjacent). Longest chain of pairs consistent in both orders (patience sort); conflicting pairs
  fall back to their own key positions. Between places: A's then C's (so with no pairs = old order).
  `Evaluation.order` carries it to `displayList(_:order:)`. Ink layout (A then C indices) unchanged, because
  DrawingCorrection, prepareBend and handover partners index it.
- ENG-3: a cut piece (lattice) is addressed by its own samples; a moved piece drops its lattice in
  `DrawingCorrection.Line.mapping`, the same rule placedInk already used. Old saved corrections on lattice
  pieces (count included lattice samples) no longer apply — candidate unmerged, never shipped (verify).
- ENG-4: evaluator cannot tell "copy pasted while original existed, original deleted later" from
  "original deleted, redrawn" from the final drawing. Needs an observation at edit time (app code) or a
  ruling. testReproENG4… in InbetweenWarpLogicTests is a repro only; remove before green.

## Dead ends
- First ENG-1 fixture passed on the old product: the engine orders an eraser along its line regardless of pen
  direction, so the nick must sit at each end of the eraser in turn (now covered).

## Open
- Owner scenes are one colour, no erasers/fills: order should not change pixels (source-over same colour
  commutative up to rounding). Probe proves it.

## Gotchas
- xcodebuild needs sandbox off. Build outside ~/Desktop (worktree is in ~/PaintWork).

## Next step
Done; reported. Mutations (drawOrder keeps no places; DrawingCorrection.points includes lattice) turned all
4 new tests red (mut.log). Release InbetweenScrubBench before/after interleaved twice, timed alone: no change
beyond noise (bench.out, bench-owner.txt). ENG-4 open: needs a ruling (see report). Delete this file before merge.
