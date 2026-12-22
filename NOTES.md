# Sharp zoom (TODO 32, V4 first milestone) — worker notes, deleted before merge

**Goal and done-bar.** When a zoom or pan stops on a stopped frame, the exact picture of what is on screen appears by
decoding only the tiles in view, the coarser one up until then. No full decode in a pinch or pan; main never waits;
partial pictures never in the ring, in play or exported; swap only if document version and view geometry match then; a
failed draw keeps the previous picture; one hold, one completion. No builds, simulators or tests in this task.

**State.** Branch `tmp/dec19-sharpzoom` on 242202f1 (rebased `--onto 242202f1 287ffd60`). Nothing running. Product code is
written and committed in 6adb37f7: **never compiled, never run, and the CanvasView half was only partly re-read**.
The tests for it are NOT written; only the earlier 4ec7e669 and 3da78a7a tests exist. `BakedWindowReader.swift` is in the
test target (pbxproj linted, no duplicate ids).

**Decisions and why**
- The ring stays at the half level for a stopped zoom into part of a big canvas; `BakedWindowReader` reads the window's
  tiles as an answer. Whole full level only for play, or when it is no more than 4 window surfaces of bytes (spec 2.2).
- `FrameBaker`: the playhead's own ring fill is an answer, and the display's request joins it. Not "ask through
  `requestRead`": `testRingBudgetRefusal…` needs a ring refusal not to leave a picture in `answered`.
- An edit close up waits for its sharp part (live pair stays); a frame step shows the half at once, then sharpens.

- The ring being refused memory, and a part being refused, are different: a declined part is not asked again until the view
  or frame changes (`stop()` clears it), so a refusal cannot loop.
- `mayGoUp`: a draw with a part needs view, document and stopped play all current; a whole one of the picture already up
  needs the view current; a new picture goes up wherever the view is. `bakedFrameWasRefused` re-asks only for a moved view
  or a dropped part, never for a document mismatch or failed draw (hot loop).

**FrameBaker.swift edits** (kept small; a strip-planning fix follows there): `displayLevel` doc, `BakedPicture.key`,
`windowReader` built in init, `ringAnswer` joining in `requestRead`/`topUpRing`/`finishRingFill`, one notification in
`finishRead` through `frameOnScreen(showing:)`, `reset()` lets the reader go.

**Dead ends.** Routing the playhead's ring fill through `requestRead` (above). Treating a rect off the frame as a bad file:
it deleted a good bake, so it is `.declined`.

**Open problems, unproven**
- During a continuous pan or pinch every draw of the picture already up is refused, so revealed edges show the 1024 px
  under-picture until the view stops; today they refresh. The brief's geometry rule asks for it. Look at it on screen.
- A frame step zoomed in shows the half, then sharpens (crisp today). Overlapping tiles are read again after a pan.
- `updateBakeLevel` runs on view moves and on settle; check it also runs when Play starts and stops while zoomed in, or the
  ring stays at the half in play and the part is not let go. Not checked.
- `viewMoved` runs on every `redrawWindowPicturesForTheView`; check no caller fires it with the view still.
- Likeliest compile faults: actor isolation of `BakedWindowReader`/`BakedWindowPicture` and of `mayGoUp`/`bakeLevel` in the
  test target; use of `self` in `FrameBaker.init`.

**Gotchas.** App target defaults to MainActor, the test target does not. CanvasView.swift is not in the test target.
`run.sh`'s gate list does not name a new test class: pass it explicitly. The `zoom:` field stays three ints.
`testBakedWindowAtFractionalAngles…` is a pin that was probably green before the change too.

**Tests still to write**
- Store: `readWindow` equals the crop of a whole read (raw and LZ4, ragged edge, seam); only tiles in view decoded; cancel
  mid-read throws and returns the grant; refused memory and off-frame rect `.declined` with the file kept; damaged tile in
  view `.unavailable` and file gone, outside view still decoded.
- Reader (`VirtualExecutor`): one read and one landing, second ask joined, covering pan `.held`, move cancels, new key
  supersedes, declined not re-asked until `stop()`, damaged file reported, `letGo` releases; ring and whole-full counts unchanged.
- Window: level hysteresis, `wholeLevel` (moving, playing, small canvas), `mayGoUp` table (edit mid-read, Play starting, stale
  view), sharpened draw equals the whole when covered and elsewhere falls back to it.
- Baker: a file damaged in view is baked again. UI: step, Play and a stroke while zoomed in.

**Next step.** Re-read `git show 6adb37f7`, settle the two "check" items above, write the tests, then
`bash ~/PaintWork/dec19-sharpzoom/run.sh gate1`, and `run.sh new1 <NewClass> FrameExportSessionLogicTests SchedulerLogicTests
BakeWiringLogicTests`. Then the V4 "as built" line in docs/VIEWPORT_RENDER.md §4.
