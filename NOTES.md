# NOTES — tmp/dec6-ipadtest (worker hand-off; delete before merge)

## 1. Goal and done-bar
`tools/ipad-test.sh` runs XCTest classes on the owner's iPad 9 (`E3B83820-DF74-5042-B52B-0D5BA17E4877`) as the
test-only app `Starg.PaintSoftware.tests`. Done = one proof run of a modest set of logic classes green on the iPad,
xcresult `totalTestCount` reconciled with the static `func test` count, `Starg.PaintSoftware` untouched (before/after
`devicectl device info apps`), the TESTING.md "On the iPad" section, device-vs-simulator time if both exist; then
NOTES.md deleted, rebased, duplicate-id check `[]`. **Do not merge** (orchestrator merges).

## 2. State
- Branch `tmp/dec6-ipadtest`, rebased on origin/main `1cb8f3a6` (dup-id check `[]`). Committed: script, pbxproj
  (`APP_BUNDLE_IDENTIFIER`), TESTING.md "On the iPad" draft, script: static count for whole-class selectors.
- Nothing running. The stale iPad lock (dead pid 77373) was reclaimed by run 2 and released.
- **Run 2 (17:35, Debug, 6 classes, static 55)**: CanvasFilter, HueColorizeEffect, LiquifyGrab, FrameRate,
  AppSettings, RasterVectorParity LogicTests. Build 176 s (buildlock slot free at once), test 79 s → **failed before
  any test**: `The test runner failed to initialize for UI testing. (Timed out while enabling automation mode.)`
  xcresult total=1 failed=1 (the runner error). Output `~/PaintWork/dec6-ipadtest/run2.out`, `run2-summary.json`.
- **Owner's app untouched**: `Starg.PaintSoftware 1.0.43 3477` before and after; test app and runner uninstalled
  (only `Starg.KevinArchiveWDA.xctrunner` remains, not ours). Evidence `~/PaintWork/dec6-ipadtest/`.

## 3. Decisions and why
- App id only via project-level `APP_BUNDLE_IDENTIFIER` (a command-line `PRODUCT_BUNDLE_IDENTIFIER` renames the runner
  too). Ids and `.xctestrun` verified before install; uninstall guarded to the two test ids.
- UI classes refused unless `IPADTEST_ALLOW_UI=1` (shared Photos library).
- Compile `generic/platform=iOS` under buildlock; iPad lock for the device run only. Proof run in Debug (cheaper
  compile; Release is the orchestrator's batched run).
- Did not retry run 2: the brief says an unreachable iPad is written down, not looped on.

## 4. Dead ends
- Run 1 (predecessor, Release, fast tier) never got past a swap-starved build; killed by the orchestrator.
- `lockState.passcodeRequired == false` is NOT proof the runner can enable automation mode (run 2).

## 5. Open problems
- Why automation mode timed out with `passcodeRequired=false`: likely the screen was dark/asleep (no passcode needed
  inside the grace period), or iOS showed an on-iPad automation/passcode prompt, or Settings → Developer → Enable UI
  Automation is off. Needs someone at the iPad (screen on, unlocked) — one rerun then answers it.
- If a dark screen is the cause, the pre-check could additionally require the display on; no API found yet.
- `ab-ipad.sh` does not take `/tmp/paintapp-ipadlock` (follow-up).
- No simulator timing for the same 6 classes yet (not run: no Release sim builds, slots busy).

## 6. Gotchas
- `PaintSoftwareUITests` is a UI-test bundle: even logic classes need UI automation on the iPad.
- Edit `tools/ipad-test.sh` by write-then-`mv` while a run is live. xcodebuild needs the sandbox off.
- `build/ipad-test/` is wiped each run — copy results to the evidence folder first.
- The session shell is zsh: loops over a space-separated class list need `bash -c` (no word-splitting).

## 7. Next step
With the iPad awake and unlocked (screen on), from the worktree, sandbox off:
`CONFIG=Debug tools/ipad-test.sh -only-testing:PaintSoftwareUITests/CanvasFilterLogicTests -only-testing:PaintSoftwareUITests/HueColorizeEffectLogicTests -only-testing:PaintSoftwareUITests/LiquifyGrabLogicTests -only-testing:PaintSoftwareUITests/FrameRateLogicTests -only-testing:PaintSoftwareUITests/AppSettingsLogicTests -only-testing:PaintSoftwareUITests/RasterVectorParityLogicTests > ~/PaintWork/dec6-ipadtest/run3.out 2>&1`
Expect `xcresult total=55` and "static func test count: 55 — matches". Then fix TESTING.md's "Not yet proven" line
with the counts and wall time, delete NOTES.md, commit, rebase, dup-id check, report.
