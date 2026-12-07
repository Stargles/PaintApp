# NOTES — dec7-pcsound (playcheck red: "the scene's sound played for the 12 s of play (value nil)")

## 1. Goal and done-bar
Triage the red install gate on main b6b87b2b (PlaycheckGateUITests.swift:105). Decide environment vs code.
Code: red logic test, fix, own classes green, mutation-checked, playcheck green. Environment: two playcheck
runs green, show why the first was not, file it in BUGS.md with the evidence. Do NOT merge.

## 2. State
- Branch `tmp/dec7-pcsound` from origin/main d92632a0, worktree `~/PaintWork/PaintApp-dec7-pcsound`. Only this
  file is committed; no product or test code changed.
- Simulator: `dec7-pcsound` = 31C3CA00-A5A9-4582-9EBF-BC628198A243 (mine; delete when done).
- **Running**: `tools/playcheck.sh 31C3CA00-… -configuration Release ONLY_ACTIVE_ARCH=YES` started 02:58, with
  `PLAYCHECK_OUT=~/PaintWork/dec7-pcsound-evidence/playcheck-run1`; stdout in
  `~/PaintWork/dec7-pcsound-evidence/playcheck-run1.out`. At 03:59 it was still compiling the
  PaintSoftwareUITests target in Release (the Mac at 1 % idle, 14–15 GiB of 16 GiB swap used, four other
  xcodebuilds live). Find its PID with `pgrep -f "playcheck.sh 31C3"`.
- Evidence folder `~/PaintWork/dec7-pcsound-evidence/`: `run1-attachments/` (exported from the failed
  batch xcresult), `run1-frames/strip.png`, `strip2.png` (play button crops from its screen recording),
  `baked-transport.png`, `run1-simlog.txt` (log of sim 808F22AF 02:54:20–02:55:15).

## 3. Decisions and why
- Ruled the seed IN: the failed run's `playcheck-baked` screenshot shows the "Sound 1" row with its waveform,
  and the census shows `r1lateBy=…sound_import=1`. Import and placement are not the cause.
- The value read was "silent", not a count: `AppleSoundOutput.presentedSampleTime` clamps to ≥ 0 while
  started, so a running device always reads "sound N" (N ≥ 0 parses). "nil" in the message = not "sound ".

## 4. Dead ends
- Audio errors: none in the app log; no `soundUnavailable` notice (every AX probe says `notices:none`).
- Process: test t=0 ≈ 02:53:03.6 (failure at 02:55:11.73 = t 128.10). The **play tap** was synthesized at
  t=88.40 → 02:54:32.0; the **stop tap** at t=101.80 → 02:54:45.4. The audio engine's only start
  (`AVAudioEngine start` / `Starting AURemoteIO`) is at 02:54:45.77 — on the **stop** tap. Nothing audio
  at 02:54:32. So the first tap did not start playback at all; the second started it.

## 5. Live hypotheses and open problems
- **The first tap did not reach `togglePlayback`.** The failed run's screen recording shows the play glyph
  drawn **grey** (others white) from ~t=56–60 s of the video to ~t=100, frame label stuck at "Frame 1/6";
  after the second tap it is the pause glyph and frames advance (strip.png, strip2.png). Nothing in the code
  disables it (`AnimationTimeline.transportControls`, no `.disabled` on it or on an ancestor in
  `DrawingView`), so grey = a stuck **pressed** highlight, or a busy main thread swallowing the tap.
- Contradiction to resolve: the `playcheck-baked` screenshot (XCUIScreen, t≈82.8) shows the play button
  **white** (`baked-transport.png`) while the recording shows grey at the same moment.
- Environmental lean: the failed run had the Mac at 0 % idle; this re-run is slower still. If the re-run is
  green, run a second (brief asks for two) and file in BUGS.md. If it reproduces, read `play.isEnabled`/
  `isHittable` and the value immediately after the tap in a probe test before touching product code.

## 6. Gotchas
- `tools/playcheck.sh` builds under `simlock.sh`, not `buildlock.sh`; a cold Release build of the
  UI-test target took > 60 min under today's load.
- zsh does not word-split `$L` in ffmpeg arg lists: use an array.
- Video t ≈ test t (the change to pause shows between video 101 and 102 s, the stop tap at test 101.8).

## 7. Next step
Read `~/PaintWork/dec7-pcsound-evidence/playcheck-run1.out` (and `playcheck-run1/test.log`); if the run
finished, check `grep -n "sound\|playButton" playcheck-run1/test.log` and the play phase's screenshots/video.
