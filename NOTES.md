# F4a — shot sound, model and play (worker notes)

## 1. Goal and done-bar
FILM_AND_SOUND.md §6 row F4a: `ProjectManifest.soundTracks`, `Role.sound` → `audio/`, Add → Import Sound (Files),
play; recorder by reflection + `tools/recording-scene.py`; "sound dirties no frame" pin; round-trip against a package
an older build wrote; UI test (`-uiTestSeedSound`, presented samples advance on an accessibility value); playcheck +
one new assertion. Gate: Debug build-for-testing under buildlock, ONE simlock test-without-building of the classes
below, executed == static count, mutations red, seam/ui/pbxproj checks. No merge (orchestrator merges).

## 2. State
Branch `tmp/dec7-f4a`, worktree `~/PaintWork/PaintApp-dec7-f4a`. Commits: e0abf76e (feature), b0dc0752 (three fixes
from run 1), e0d1a9b3 (playcheck assertion, seed order, docs). Simulator of my own: `dec7-f4a`
DBC73A42-1DCB-4B64-9712-DD92FF61D70B (delete when done). Evidence: `~/PaintWork/evidence-dec7-f4a/` (delete when done).
Run 1 (bytes of e0abf76e): 399 executed = 399 static, 3 red — all fixed in b0dc0752. Run 2 (bytes of b0dc0752 or later —
whatever is on disk when its build gets a slot; HEAD e0d1a9b3 + this file) was still queued for a build slot at 20:47
(45 min): both buildlock slots held by other sessions' live Release builds (PIDs 88328, 97183), three more waiting.
My chain: zsh 68736 → `tools/buildlock.sh` 68760, then the same shell runs the simlock test run; logs
`~/PaintWork/evidence-dec7-f4a/build3.log` and `test2.log`; result in the newest `build/DerivedData/Logs/Test/*.xcresult`
(it may have been killed when this session ended — check `ps -p 68760` and the log tails before trusting it).
Classes (static 399): SoundDocumentLogicTests FrameBakerLogicTests SceneRecordingLogicTests SoundPlaybackLogicTests
SoundTransportLogicTests SoundCueLogicTests AppleMediaLogicTests ProjectPackageLayoutLogicTests ProjectSaveLogicTests
ProjectStorageIntegrityLogicTests SaveDamageGateLogicTests VideoElementLogicTests BackupManagerLogicTests
HistoryNoticeLogicTests RecordingLogicTests AutosaveLogicTests EditorStateLogicTests SoundImportUITests AddMenuUITests.

## 3. Decisions and why
- A missing/failed sound copy at save is logged and the clip kept (VIDEO's rule), not a refused save: a lost staged
  file must not block saving the drawing. `soundFilesForSave` lists only files that exist.
- No validator check for `audio/` files (same reason; video does not either).
- An import lands on a NEW track "Sound N" at the playhead (never on a placed clip) until F4b's rows exist.
- Import runs as an R1 scheduler job (copy + measure off main); `soundFileURL` resolves against `projectURL` at
  ask time so a save that renames the package moves nothing.
- Play button `accessibilityValue` = `sound <n>` / `silent`, a plain String (a LocalizedStringKey formatted 816,667).
- SceneRecordingLogicTests' own walker now names labelled tuple members (the recorder's existing rule).

## 4. Dead ends
- `timeout` does not exist on this Mac (exit 127); use a deadline loop.

## 5. Open problems
- F4b must keep an `audio/` file an undo step still names when it adds clip delete.
- Playcheck not yet run with the new assertion (`tools/playcheck.sh DBC73A42-…`, erases my own sim).

## 6. Gotchas
- `-uiTestSeedSound` runs last in `createCanvas` and only stretches a one-frame document.
- Mutation scripts: `/private/tmp/claude-501/s/946775195291/scratchpad/mut/mut.py A|B|C` (restore with git checkout).

## 7. Next step
Rerun the class list above in one simlock `test-without-building` (after `tools/buildlock.sh xcodebuild
build-for-testing … -derivedDataPath build/DerivedData`), then mutation batches A/B/C, then playcheck.
