# NOTES — tmp/dec6-ipadtest (worker hand-off; delete before merge)

## 1. Goal and done-bar
Build `tools/ipad-test.sh [xcodebuild test args]`: runs the `PaintSoftwareUITests` bundle on the owner's iPad 9
(`E3B83820-DF74-5042-B52B-0D5BA17E4877`) and prints the xcresult counts. Hard rules: the app under test has its own
bundle id (never `Starg.PaintSoftware`; never uninstall/reinstall/launch the owner's app); a locked iPad exits
non-zero at once with a message; its own lock `/tmp/paintapp-ipadlock`; signing per DEVICE.md. Done =
1. the whole fast tier run once on the iPad, Release; 2. xcresult `totalTestCount` == static `func test` count
(the script prints both), failures and wall time reported; 3. each failure listed as device-only or not, fixing only
obvious simulator assumptions; 4. the owner's app checked before and after (`xcrun devicectl device info apps`);
an "On the iPad" section in docs/TESTING.md (command, what it protects, a third slot beside simlock's two); commit
with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; **do not merge**. Final report: tip sha, counts and
wall time, device-only failures, the before/after app check, and `BRANCH: tmp/dec6-ipadtest`.

## 2. State
- Worktree `~/PaintWork/PaintApp-dec6-ipadtest`, branch `tmp/dec6-ipadtest`, base `3a1a3071` (NOT yet rebased on
  origin/main, which has `005d84c3` adding `tools/buildlock.sh` — rebase before the next run; the script now calls it).
- Commits: `deebfb49` (pbxproj + first script), `c5f7b7ec` (buildlock, generic build, iPad lock only for the device
  run), then this NOTES.md commit.
- **Running: proof run 1** started 14:24 with the FIRST script version (`deebfb49` bytes; bash keeps the old inode —
  later edits were written by rename, so it is unaffected). PIDs: script 77373 (subshell 77870), xcodebuild 77871,
  swift-frontend 78233 — **SIGSTOPped by the orchestrator's build queue (state T)**; it resumes them. Do not kill.
  It holds `/tmp/paintapp-ipadlock` (pid 77373) for its whole life (old version took the lock before the build).
  Output: `~/PaintWork/dec6-ipadtest/run1.out` (the script's stdout/stderr: counts, failures, wall, owner before/after).
  Log: `build/ipad-test/xcodebuild.log`; result bundle `build/ipad-test/result.xcresult`; derivedDataPath
  `build/DerivedData-ipad` (all in the worktree). Built for `-destination platform=iOS,id=E3B8…` (old version).
- Evidence folder `~/PaintWork/dec6-ipadtest/`: `apps-before.txt` (devicectl app list before any run).
- **Owner's app before (14:22 and 14:24): `PaintSoftware Starg.PaintSoftware 1.0.43 3477`.** Also on the iPad:
  `Starg.KevinArchiveWDA.xctrunner` (not ours; leave it).

## 3. Decisions and why
- `APP_BUNDLE_IDENTIFIER` is a **project-level** setting (Debug and Release, = `Starg.PaintSoftware`); only the app
  target's `PRODUCT_BUNDLE_IDENTIFIER = "$(APP_BUNDLE_IDENTIFIER)"`. Overriding it on the command line renames the
  app only; the runner stays `Starg.PaintSoftwareUITests(.xctrunner)`. Verified with `-showBuildSettings` both configs,
  default and overridden; duplicate-id check `[]`. (A command-line `PRODUCT_BUNDLE_IDENTIFIER` hits both targets.)
- Test app id `Starg.PaintSoftware.tests`. No entitlements in the project; `Starg.PaintSoftware` appears in source only
  as Logger subsystems — nothing else keys on the bundle id.
- Build-for-testing, then verify (app id, runner id, no string in the .xctestrun equals the owner id), then
  `test-without-building -xctestrun` — so nothing is installed before the ids are checked.
- At exit the script uninstalls the test app and the runner (guarded `uninstall_ours`), so the owner never sees a
  second "PaintSoftware" icon he could draw in.
- UI classes are refused unless `IPADTEST_ALLOW_UI=1`: some write to the iPad's shared Photos library. The fast tier
  has no PHPhotoLibrary use (grepped).
- Lock check: `devicectl device info lockState --json-output` → `result.passcodeRequired` must be `false`.
- Per orchestrator (Dec 6): compile under `tools/buildlock.sh` only; the iPad lock covers the device run only;
  compile for `generic/platform=iOS` (a device destination makes Xcode wait for an unlock). Proof run stays Release.

## 4. Dead ends
- The first wait loop matched nothing and hit its 57-min deadline: the build was swap-starved (~15–18 GB swap, ~10
  builds), not failed.

## 5. Open problems
- Unknown whether the generic-built xctestrun installs and runs on the iPad (expected yes; run 1 used a device build).
- Whether the runner keeps running if the iPad auto-locks mid-run (the script greps the log for lock text → exit 2).
- PerfBaselineTests timing bounds may fail on the A13 — triage per brief item 3.
- `ab-ipad.sh` does not take `/tmp/paintapp-ipadlock`; it should (follow-up, not in this brief).

## 6. Gotchas
- Edit `tools/ipad-test.sh` only by write-new-then-`mv` while a run is live (bash reads the script lazily).
- xcodebuild needs the Bash sandbox disabled. `owner_app` output has a trailing space; before/after compare equal.
- `build/ipad-test/` is wiped at the start of every run in that tree — copy results to the evidence folder first.

## 7. Next step
When run 1 ends (`grep -E "^wall:|build failed|LOCKED|not available" ~/PaintWork/dec6-ipadtest/run1.out`): copy
`run1.out`, `build/ipad-test/summary.json` to `~/PaintWork/dec6-ipadtest/`; record counts/failures/wall; run
`xcrun devicectl device info apps --device E3B83820-DF74-5042-B52B-0D5BA17E4877 | grep Starg` (expect
`1.0.43 3477`, and no `Starg.PaintSoftware.tests`). Then `git fetch origin && git rebase origin/main`, and prove the
current script once (e.g. a small selector) from the worktree, sandbox off:
`tools/ipad-test.sh -only-testing:PaintSoftwareUITests/PerfBaselineTests` (or the whole fast tier: `tools/ipad-test.sh`).
Then triage failures, write TESTING.md "On the iPad", delete NOTES.md, commit, report.
