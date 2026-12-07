# F4b hand-off notes (temporary — delete before merge)

## 1. Goal and done-bar
FILM_AND_SOUND §6 F4b: `LayerStackRow.sound`, waveform drawing, move/crop/split/delete of sound clips, volume and
fades in the dock card; plus a test that a second import lands on a new track, and F4a's hand-off rule (a deleted
clip's `audio/` file kept while an undo step names it). Gate: Debug build under main's `tools/buildlock.sh`; ONE simlock
`test-without-building` of the classes below, executed == static (372); the row's cold-start UI test with a 1080×810
screenshot looked at; mutation batches red; seam/ui-identifier/dup-id checks. No merge; no Release; no fast tier.

## 2. State
Branch `tmp/dec7-f4b`, worktree `~/PaintWork/PaintApp-dec7-f4b`, tip 63a0a939 + this file. Everything committed.
Simulator `dec7-f4b` deleted after the gate (gate.sh reads its UDID from the scratchpad: make a new one and write it there).
Gate running (started ~03:20Z Dec 7): `/private/tmp/claude-501/s/052629720166/scratchpad/gate.sh` with `CLASSES` =
SoundEditLogicTests SoundDocumentLogicTests SoundPeaksLogicTests SoundPlaybackLogicTests SoundTransportLogicTests
SceneRecordingLogicTests FrameBakerLogicTests LayerTreeCharacterizationTests TimelineRowLayoutLogicTests
TimelineLayoutKeyLogicTests UndoSpillLogicTests UndoRepairLogicTests BottomDockLogicTests
TimelineGestureArbitrationLogicTests SoundRowsUITests SoundImportUITests AddMenuUITests TimelineGestureUITests
UndoAndLayerHistoryUITests TimelineRulerUITests TimelineZoomPanUITests BottomDockTouchUITests
TimelineBakeIndicationUITests (static 332 logic + 40 UI = 372). Logs: `~/PaintWork/dec7-f4b-evidence/gate.log(.build)`.
Evidence folder `~/PaintWork/dec7-f4b-evidence/` (screenshots `sound-row-cropped-card-docked.png`, `sound-row-playing.png`
from dev run 2, where SoundEditLogicTests 13/13 + SoundRowsUITests 1/1 passed).
Already done: checks ui-identifiers/ui-helpers/media-seam/scheduling-seam clean; dup-id check `[]`; spec row + TODO 28/30.

**Gate result (Dec 7):** Executed 372 = static 372; 370 passed, 2 failed in setup (BottomDockTouchUITests
`testTheInterpolateBarIsTheDocksCardAndMoveAndSelectTakeItsPlace` line 165 canvas.host absent at 5 s;
TimelineBakeIndicationUITests `testUndoingAStrokeMarksTheSceneUnbakedAndTheBarClearsAgain` "Setup: the whole scene is
baked"). Isolated rerun of the two: both PASS alone (`~/PaintWork/dec7-f4b-evidence/rerun.log`) — environmental.
Mutations NOT run (weekly usage 97%, stopped there per AGENTS). Simulator deleted; a successor makes its own.

## 3. Decisions and why
- `.sound(id:)` is a `LayerStackRow` case (spec), but only `CanvasManager.timelineRows` adds them; `layerStackRows` (Layers
  panel) holds none; `LayerRowModel.init` preconditions on it. `keyframeTarget` became optional (sound has none).
- Clips on a row never overlap: move/crop stop at the neighbour (a standard editor's no-overlap; no data loss on touch).
- Tail crop extends only once the file's length is known (from the waveform read); no manifest field added.
- Deleting a row's last clip removes the row (rows are made by import; no add-row verb, so an empty row could never go).
- Split keeps fade-in on the head, fade-out on the tail; the cut gets none.
- Tap picks a clip (card docks); a second tap opens Split at Playhead / Delete — the cel's two-stage tap.
- Move = press-and-hold then drag (cel idiom; a plain body drag scrolls the timeline).
- Sound card outranks interpolate/effect/stream bars, yields to Select/Text/gradient and the Move bar.
- Hand-off rule: `UndoHistory.Action.soundAssets`; `soundFilesForSave` = rows' files ∪ `history.soundAssetsNamed`.
- `-uiTestSeedSound` writes an inaudible 8 Hz wave (was silence) so a waveform draws; playcheck asserts only samples.
- Sound row view covers only the visible window (bounded backing store); redrawn on scroll (`updateSoundRowsViewport`).

## 4. Dead ends
- XCUITest `otherElements["timeline.soundClip.0.0"]` finds nothing: the element has the button trait; use `descendants(matching: .any)`.

## 5. Open problems
- Not built: moving a clip to another row, snapping to playhead/clip edges, track mute/solo UI, on-disk peaks, fade
  handles on the clip itself. Playcheck and bar 7 sweep not run (not this worker's).

## 6. Gotchas
- `CanvasFixture.manager()` already has one undo step: count steps relative to it.
- A thrown job never lands (`Scheduler.submit`), so a waveform job returns an outcome enum instead of throwing for "declined".
- simlock slots were busy ~10 min per run on Dec 7.

## 7. Next step
When the gate finishes: `xcrun xcresulttool get test-results summary --path "$(ls -dt build/DerivedData/Logs/Test/*.xcresult | head -1)"`
→ expect 372 passed. Then mutations: `python3 /private/tmp/claude-501/s/052629720166/scratchpad/mut/mut.py A` (SoundEdit:
M1–M6, run SoundEditLogicTests; each targeted test red), `git checkout -- .`, then `mut.py B` (M7–M12, run SoundEditLogicTests
+ SoundRowsUITests), `git checkout -- .`, rebuild clean. Then delete simulator + NOTES.md, rebase on origin/main, dup-id check, report.
