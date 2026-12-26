# TODO 32 · Live drawing after a pinch

Dec 26. Owner failure confirmed twice on e84295da and 6c54abd2; see ~/PaintWork/dec26-order.
4 red strokes remained while the far blue line and paper vanished until picture 4 after a pinch.
Control correct from picture 1. Used a 3,768-stroke cel, direct touch, simulator-only delays to
expose the race. No device claims. Candidate eec4c1b9 107/107 Debug, both first pictures right,
LayerOrder 8/8, Playcheck zoom 1/1. UI helpers, identifiers and project IDs clean. fault1 9/9
run, failures confirmed for gate + owner, stale patches, skipped revisions, disjoint writes,
full canvas, memory limit, refusal, mask. Inspection caught a one-pixel seam (236 grey at 1042).
seamRed 8/8 run, both genuine reds after adding tests: below-fit gap x1042 y598 and 16,128
bytes held for an odd square vs 15,876 reserved. Commit 1f6490c0 uses 4 disjoint hard clips,
one bitmap and exact stride, verification in progress in ~/PaintWork/dec26-livezoom/seamGreen.

Lane only by agreement with root. Check logs, xcresult via ./check and ./extract in evidence
folder from worktree. Run ~/PaintWork/dec26-livezoom/mutate fault2 and moving separately
(restore automatically in finally, check status). Confirm real red and no unexplained failures.
Moving lengthens the pinch to 1.2 s with a MidGestureSampler and times the reduction separately.
Inspect frames in motion, first fit, below fit and settled at iPad 9 size. Follow with broad Debug
including InkContinuityUITests, PlaybackSurfaceUITests, SandwichCompositingUITests and the gate.
No Release, iPad, fast tier or rebase. Keep best before/after, small report, remove NOTES on handover.
Sharp zoom worker moved the bake to a reusable pair; share reduced/covers helpers when integrating.

Dec 26 08:01 UTC. 1f6490c0 seamGreen 37/37. fault2 7/7 run, 7 assertions failed as intended
(release, missing and overlapping turned strips, cancelled write, reuse, stale image, transparency).
moving 2/2, two pictures in flight inspected as well as settled, measured 6 reductions of a synthetic
5000² image (32.9–45.3 ms Debug, 1MiB each released to zero) and 120 reuses with no new bitmaps.
Marked 01–05 pictures and REPORT.md ready in ~/PaintWork/dec26-livezoom. broad run underway on
restored source via same folder's broad script. Reconcile counts, clean all but report and 5 marked
pictures, remove NOTES, release lane to root. The full fast tier and install gates are root's.
