# Sharp zoom (TODO 32, V4 first milestone) — worker notes, deleted before merge

**Goal and done-bar.** When a zoom or pan stops on a stopped frame, the exact picture of what is on screen appears by
decoding only the tiles in view, the coarser one up until then. No full decode in a pinch or pan; main never waits;
partial pictures never in the ring, in play or exported; swap only if document version and view geometry match then; a
failed draw keeps the previous picture; one hold, one completion. No builds, simulators or tests in this task.

**State.** Branch `tmp/dec19-sharpzoom` on 242202f1 (rebased `--onto 242202f1 287ffd60`). Nothing running.

**Decisions and why**
- The ring stays at the half level for a stopped zoom into part of a big canvas; `BakedWindowReader` reads the window's
  tiles as an answer. Whole full level only for play, or when it is no more than 4 window surfaces of bytes (spec 2.2).
- `FrameBaker`: the playhead's own ring fill is an answer, and the display's request joins it. Not "ask through
  `requestRead`": `testRingBudgetRefusal…` needs a ring refusal not to leave a picture in `answered`.
- An edit close up waits for its sharp part (live pair stays); a frame step shows the half at once, then sharpens.

**Next step.** Write the code: store read, reader, baker, window draw, CanvasView, tests.
