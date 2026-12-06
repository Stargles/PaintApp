# NOTES — F2 (FILM_AND_SOUND.md §6), worker hand-off. Temporary: delete before merge.

## 1. Goal and done-bar
Build F2 exactly as §6's row says: `Platform/AppleSoundOutput`, `AppleSoundDecoder`, `AppleMovieWriter`
(VideoFrameWriter moved + audio input), `FrameExportSession` on the `MovieWriter` protocol,
`tools/check-media-seam.py` clean with a shrunk allowlist. Tests: decode bundled 1 s wav/m4a (duration, samples);
movie with sound round-trip via `AVAssetReader` (frame count, audio within one frame); existing export UI tests green.
Gate: ONE own-class run on own iPad 9 sim, **now Debug** (rule changed Dec 6, main 005d84c3:
`tools/buildlock.sh xcodebuild build-for-testing … -configuration Debug`, then `tools/simlock.sh xcodebuild
test-without-building …` same derivedDataPath). No full fast tier. Don't merge. Delete own sim at end.
Final report (to parent via send_message session_id "parent", then archive self): files + line counts, classes run
with xcresult counts, mutation checks (§ below), tip sha, a `BRANCH: tmp/dec6-f2` line.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec6-f2`, branch `tmp/dec6-f2`, based on 3a1a3071 (NOT yet rebased on
  origin/main 005d84c3, which carries `tools/buildlock.sh`). Everything committed; tip = the commit adding this file.
- A **Release** `build-for-testing` (derivedDataPath `~/PaintWork/PaintApp-dec6-f2/build/DerivedData`, destination
  the sim below, log `/private/tmp/claude-501/s/168291990666/scratchpad/f2-build.log`) was paused, then ended with
  exit 137 (killed) mid app compile, no errors logged. Nothing is running for this branch; no build has completed.
- Own simulator created, not booted: `f2-dec6`, UDID `579B64E7-B29D-4DD4-BB82-14E764B9119D`. Delete at the end.
- macOS xctest copy of `AppleMediaLogicTests`: `/private/tmp/claude-501/s/168291990666/scratchpad/f2h/`
  (`build.sh` = clean run, `mut.sh <file> <old> <new>` = mutate a copy of a Platform file and run). 7/7 green clean.

## 3. Decisions and why
- `VideoFrameWriter` is renamed, not wrapped: `AppleMovieWriter` IS it (no two writers). `begin` now calls
  `startWriting`, so a refused size throws at begin (protocol doc says so); finish with 0 frames still throws.
- `MovieWriteFailure` (+ `couldNotAppendSound`, `stalled`) and `SoundOutputFailure` live in `Engine/Media/` so the
  export's sentences name no Apple type. Waits on `isReadyForMoreMediaData` have a 30 s deadline (was infinite).
- `FrameExportSession.init(manager:makeMovieWriter:)` defaults to `{ AppleMovieWriter() }`; `begin` runs `offMain`.
- `AppleSoundOutput`: source node is planar float — AVAudioEngine throws an ObjC exception (-10868) connecting an
  interleaved source node. Scratch buffer made at start; presented = atomic frames pulled − latency. `@unchecked
  Sendable` (main-driven; device thread touches only counter + scratch).
- Decoder: no `channelMap` — AVAudioConverter already spreads mono to both channels (mutation M1 proved it redundant).
- F1's `SoundAssetID`/`SoundClip`/`SoundTrack`/`SoundLevel`/`SoundSamples` marked `nonisolated` (brief's extra).
  `SourceTime` (VectorLayer.swift) is still MainActor by default — check build warnings for it; not changed.
- Tests: new `AppleMediaLogicTests` (7); `FrameExportSessionLogicTests` +2 (`testTheVideoIsWrittenThroughTheMovieWriter
  ItIsHanded`, `testAMovieWriterThatRefusesTheSizeFailsTheExportSayingSo`, using F1's `FakeMovieWriter`).

## 4. Dead ends
- `AVAudioFile.read` at EOF throws (nilError) instead of returning 0 frames → `Feed` checks framePosition < length first.
- Build with `generic/platform=iOS Simulator` compiled two archs; killed, rebuilt for the one sim.

## 5. Live hypotheses / open
- Not yet compiled by xcodebuild at all (only macOS swiftc). Expect possible Swift-5-mode isolation warnings/errors
  around `DecodedFrame` (MainActor by default) used in nonisolated `AppleMovieWriter`, and `CanvasFixture` usage.
- `testTheSoundDevicePullsAndItsClockRunsOnlyWhileStarted` uses the real audio device; passes on macOS, unproven on sim.

## 6. Gotchas
- App target is a synchronized group (auto-includes); test target is explicit: the 3 Platform files, the test file and
  both fixtures were hand-added (dup-id check printed `[]`). Rebase touching pbxproj → rerun the dup-id check.
- AAC re-times audio continuously from the first PTS: a wrong timescale is invisible; a start offset is not (M5b).

## 7. Next step
```bash
cd ~/PaintWork/PaintApp-dec6-f2 && git fetch origin && git rebase origin/main   # then dup-id check, check-media-seam.py
UDID=579B64E7-B29D-4DD4-BB82-14E764B9119D
tools/buildlock.sh xcodebuild build-for-testing -project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/DerivedData
```
Then one `tools/simlock.sh xcodebuild test-without-building … -configuration Debug -parallel-testing-enabled NO` with
`-only-testing:PaintSoftwareUITests/<C>` for C in: AppleMediaLogicTests FrameExportLogicTests FrameExportSessionLogicTests
CelSpanCropLogicTests PlacementLogicTests VideoImportLogicTests VideoFrameReaderLogicTests VideoFrameMapLogicTests
VideoCropLogicTests VideoBakeLogicTests StreamFileTransferLogicTests VideoSpeedLogicTests SoundClipLogicTests
SoundMixerLogicTests SoundMediaSeamLogicTests FilmEditLogicTests FilmTimeMapLogicTests FilmHistoryLogicTests
FilmStoreLogicTests VideoBakeUITests, plus ToolPanelsUITests/ (class of the export tests, in ToolsAndSelectionUITests.swift)
testExportIsInTheActionsMenuAndRunsThroughToAShareableFile, testExportingPastTheLastCelFinishesWithTheSceneEndFrame,
testCancellingAnActiveVideoExportReturnsToDrawing, testAFrameExportIsSavedToThePhotosLibraryFromTheSheet,
testAVideoExportIsSavedToThePhotosLibraryFromTheSheet, testIncludePaddingDefaultsOffAndGrowsTheExportToTheWholeCanvas.
Read counts from the xcresult; reconcile with static `func test` counts. Then delete this file (commit), delete the sim.

Mutation checks done (macOS copy, each red then restored): M2 frameCount at file rate → m4a/wav-48k red; M3 no seek →
seek test red; M4 sound never appended → movie test red (no sound track); M5b sound PTS +0.5 s → red (1.5 s);
M6 counter not advanced → device test red; M7 clock not cleared on stop → red; M8 latency added not subtracted → red;
M9 picture timescale ×2 → red (0.5 s). M1 (no mono channelMap) stayed green → code removed as redundant.
