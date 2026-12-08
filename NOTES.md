# NOTES — tmp/dec7-ipadui (worker handoff; never merge this file)

## 1. Goal and done-bar
Make UI classes run on the owner's iPad through `IPADTEST_ALLOW_UI=1 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/<Class>`
(BUGS.md "On the iPad, UI classes through tools/ipad-test.sh die at the .tests app's launch — December 7").
Done: one real UI class passes on the iPad; fix + BUGS.md update merged per CLAUDE.md; report the classes and xcresult counts.

## 2. State
Branch tmp/dec7-ipadui at origin/main 99d02f8c + this file. No code change. Warm Debug device build in
build/DerivedData-ipad (cold build was 271 s; warm should be ~20 s). Nothing running. Evidence: ~/PaintWork/dec7-ipadui-evidence/
(run2.out = the Dec 7 22:26 run; lock*.json). The iPad lock /tmp/paintapp-ipadlock is free; only Starg.PaintSoftware is installed.

## 3. Decisions and why
- Target class: BuildLabelUITests (1 test, launches with -resetGallery only, no Photos). Shortest real UI class.
- CONFIG=Debug (buildlock Debug slot, per the brief).

## 4. Dead ends / what the run showed
- Dec 7 22:27 run (Debug, BuildLabelUITests): did NOT reach the app launch. Runner failed to initialize:
  "Timed out while enabling automation mode" after 60 s, with lockState passcodeRequired=false just before.
  The script exits 2 (treated as locked). Same signature as TESTING.md's Dec 6 note: dark screen or an on-iPad
  automation prompt. Owner's app unchanged (1.0.43 / 3809). So the original launch failure was NOT reproduced.

## 5. Static checks done (all clean — the cause is not here)
- Built .tests app: entitlements only application-identifier 354YBUT74A.Starg.PaintSoftware.tests, team id, get-task-allow;
  profile "iOS Team Provisioning Profile: Starg.PaintSoftware.tests", expires 2026-12-13. Runner profile expires 2026-12-10.
- No *.entitlements file in the project; no launch-time bundle-id check. The only exit(0) paths are ProjectExport
  (-exportProject) and PlaybackProbe (-playbackProbe); no UI test passes those.
- stamp-build.sh is a run-script phase, so it runs before CodeSign (cannot break the seal).
- No device crash log for PaintSoftware; only PaintSoftwareUITests-Runner cpu_resource logs (03:30–05:32 Dec 7).
- No earlier log/xcresult of the "Failed to get launch progress" failure survives in ~/PaintWork.

## 6. Live hypotheses
- Free (personal-team) provisioning: 3-app limit (his app + .tests + .xctrunner = 3). Any other app from that team
  (e.g. a WDA runner, ab18 fixture) makes it 4 — check `devicectl device info apps` before the run.
- A Release-only difference (batch 5 ran Release); Debug may simply work once automation mode comes up.

## 7. Gotchas
- iPad is on the network only (idevice_id -l / -n empty), so idevicesyslog cannot stream its log.
- `( … ) &` inside a background Bash call detaches: find the PID with ps (it was ipad-test.sh 76637).

## Next step
With the owner at the iPad, screen on and awake:
`cd ~/PaintWork/PaintApp-dec7-ipadui && CONFIG=Debug IPADTEST_ALLOW_UI=1 IPADLOCK_TIMEOUT=600 tools/ipad-test.sh -only-testing:PaintSoftwareUITests/BuildLabelUITests`
If it reaches "Launch Starg.PaintSoftware.tests" and fails, export the xcresult diagnostics
(`xcrun xcresulttool export diagnostics --path build/ipad-test/result.xcresult --output-path <evidence>/diag`).
