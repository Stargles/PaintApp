# Sharp zoom (TODO 32, V4 first milestone) — worker notes, deleted before merge

**1. Goal and done-bar.** When a zoom or pan stops on a stopped frame, the exact picture of what is on screen appears by
decoding only the tiles in view, the coarser one up until then. No full decode in a pinch or pan; main never waits;
partial pictures never in the ring, in play or exported; swap only if document version and view geometry match then; a
failed draw keeps the previous picture; one hold, one completion. New tests proven red with the change broken, then green.

**2. State.** Branch `tmp/dec19-sharpzoom` on 242202f1 (`tmp/dec19-v0`), not merged or pushed. Product code, tests and the
VIEWPORT_RENDER.md §4 note are committed. Nothing is running; simulators and the worktree's `build/` are deleted.
Evidence and scripts: `~/PaintWork/dec19-sharpzoom` (`cover1` is the final run; `run.sh`, `mutate.py`, `mutants.sh`).
- Passed: 448 of 448, 0 skipped, 25 classes, at 1ba370f4, Debug on an iPad 9 simulator. Only this file changed after it.
- Red on purpose: every new test, at least once, with the change broken (`mut-a` to `mut-h`, `run.log`).
- Failing now: nothing.
- Never run: a Release build, the iPad, any timing, the full fast tier or UI suite, this branch on top of today's main.

**3. Decisions and why**
- The ring stays at the half level for a stopped zoom into part of a big canvas; `BakedWindowReader` reads the window's
  tiles as an answer. Whole full level only for play, or when it is no more than 4 window surfaces of bytes (spec 2.2).
- `FrameBaker`: the playhead's own ring fill is an answer and the display's request joins it (`ringAnswer`). Not "ask
  through `requestRead`": `testRingBudgetRefusal…` needs a ring refusal not to leave a picture in `answered`.
- The ring's walk skips a file the canvas is reading and goes on. It must not wait for it: see dead ends.
- An edit close up waits for its sharp part (live pair stays); a frame step shows the half at once, then sharpens.
- A declined part is not asked for again until the view or frame changes, so a refusal cannot loop.
- `mayGoUp`: a draw with a part needs view, document and stopped play all current; a whole one of the picture already up
  needs the view current; a new picture goes up wherever the view is. `bakedFrameWasRefused` re-asks only for a moved view
  or a dropped part, never for a document mismatch or failed draw (hot loop).

**FrameBaker.swift edits** (kept small; a strip-planning fix follows there): `displayLevel` doc, `BakedPicture.key`,
`windowReader` built in init, `ringAnswer` joining in `requestRead`/`topUpRing`/`finishRingFill`, the walk's `reading` skip,
one notification in `finishRead` through `frameOnScreen(showing:)`, `reset()` lets the reader go.

**4. Dead ends.** The ring's walk returning while the canvas read the frame on screen: each flip cancels that read, so play
zoomed in on 5000² froze on one frame (seen on screen; the code before did not). `testTheRingReadsOnWithoutWaiting…` pins
it; the UI play test alone does not, the freeze is a race. Treating a rect off the frame as a bad file: it deleted a good
bake, so it is `.declined`.

**5. Open problems and limits** (no hypothesis is left untested)
- During a continuous pan or pinch every draw of the picture already up is refused, so revealed edges show the 1024 px
  under-picture until the view stops; before, they refreshed. The brief's geometry rule asks for it.
- A frame step zoomed in shows the half, then sharpens (crisp before when the ring held it). Overlapping tiles are read again.
- Magnified and turned, a part and the whole frame can differ by single pixels: a sample on the border of two source pixels,
  or the frame's outermost pixel by one level (CoreGraphics' nearest). Also so before this step
  (`base1`). The pin test was byte-for-byte and was loosened to allow exactly those two; a one-pixel shift still fails it.
- Found, not touched: the onion skin has no under-picture, so its strokes are cut at the old window's edge after a pinch
  out until its own redraw lands (`zoom-edges-after-pinch-out`, with the test's 2.5 s draw delay). `CanvasPictureView`
  and `WindowSurfaceView` are unchanged on this branch.

**6. Gotchas**
- A build aimed at a simulator's id boots it, and simlock then refuses it: build for generic, make the simulator after.
- `run.sh` builds into the worktree's `build/`; the first run after this handoff is a full build.
- A test that holds the main thread sees no landing: put the playhead on a new frame before counting the ring's reads.
- `mutate.py` edits by exact text and stops if a pattern is gone, so commit first and undo with `git checkout -- PaintSoftware`.

**7. Next step.** Once 242202f1's work is on main, from this worktree:
`git fetch origin && git rebase --onto origin/main 242202f1 tmp/dec19-sharpzoom`
then the covering run again, on the rebased code (class list = `cover1`'s):
`bash ~/PaintWork/dec19-sharpzoom/run.sh cover2 BakedWindowReaderLogicTests BakedFrameWindowLogicTests FrameBakerLogicTests FrameBakeStoreLogicTests PictureSourceLogicTests BakeTileReuseLogicTests BakeInvariantLogicTests BakeWiringLogicTests BakeStripWalkLogicTests DecodedFrameRingLogicTests WindowSurfaceViewLogicTests BakeQueueLogicTests MemoryBudgetLogicTests SchedulerLogicTests FrameExportSessionLogicTests PlaybackEngagementLogicTests HistoryNoticeLogicTests CanvasLayerFilterLogicTests CanvasPresentationLogicTests SceneRecordingLogicTests ZoomEdgesUITests PlaybackSurfaceUITests PlaybackBakeUITests FrameStepUITests EffectSliderLiveUITests`
Then Release, and on the iPad time a pan zoomed in, the stop, and play zoomed in. Delete this file before the merge.
