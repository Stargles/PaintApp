# Device — the iPad install gate and deploy, the action recorder, the Windows streamer host

Moved verbatim from CLAUDE.md (Dec 2, 2026). **It binds every agent that installs on or pulls from the iPad, reads a
recording, or works on the Windows laptop**: read the relevant section whole first.

## The Windows laptop — the streamer host for TODO (27), (98), (99)

`desktop-cbr0fl6`, `100.104.85.111` on the tailnet (the iPad is `100.70.220.4`). Reach it with
`ssh -i ~/.ssh/paintapp_windows -o BatchMode=yes PC@100.104.85.111 '<powershell>'` (PowerShell 5.1, `PC` has
a full admin token). **`PC` is the admin SSH logs in as; `kevin` is the person at the screen**, and only
kevin's session can capture it (an SSH-spawned process sees a fake 1024×768 display). The streamer is a
normal program on kevin's side (`Streamer.Tray.exe`, shortcuts; nothing starts it at logon;
`SingleInstanceGuard` named pipe makes a second launch show the running window, replacing an instance that
does not answer within 5 s). The `PaintStreamer` Scheduled Task has an Interactive principal for kevin and
**no trigger** — it is how this Mac reaches kevin's session:

```bash
tools/windows/streamer-remote.sh status|start|stop|log [n]|sources|deploy|test
```

`deploy` tars `streamer/` over (use `COPYFILE_DISABLE=1` or macOS `._*` sidecars break `dotnet publish`),
builds with the .NET 8 SDK at `C:\dotnet`, publishes to `C:\Users\kevin\AppData\Local\PaintStreamer\app`
and restarts the task. GStreamer 1.26.8 is at `C:\Program Files\gstreamer\1.0\msvc_x86_64` (the MSI
series; 1.28 moved to an `.exe`). `winget` fails over SSH; use direct installers. A locked laptop cannot be
captured or unlocked from here (the streamer says "The laptop is locked" and waits). Prove the laptop end
with `tools/stream/stream-client-check.py --host 100.104.85.111` and the iPad end against
`tools/stream/fake-streamer.py --pattern`; STREAM.md §4 is the rest.

## Deploy to iPad

### The ship gate — `tools/ship-gate.sh <sha>`, green before any new build installs (owner, Dec 8)

*"When you ship, you will have complete confidence that every single thing in the app is working."* A new sha reaches
the iPad only through **`tools/install-ipad.sh <path>/PaintSoftware.app`**, which runs the gate first and refuses on any
red; the auto-resigner asks the same gate before it builds or installs new code (it renews the installed source
otherwise), `tools/resign/install.sh` makes the old `~/PaintApp/deploy/deploy.sh` refuse, and
`.claude/hooks/ship-gate-guard.sh` refuses a bare `devicectl … install app` typed by an agent. The gate reads
`~/PaintWork/ship-<sha8>/`, filled by running each piece with `SHIP_EVIDENCE=<name>` (the script files the result and a
`.meta` saying which clean sha, configuration and destination ran it — `tools/ship-evidence.sh`):

**Where each piece runs.** Run the full correctness UI suite (a) serially on your own landscape iPad (9th
generation) simulator, with the native lane reserved through the complete run. It produces one xcresult. Run
playcheck (b) and fast tier (e) on your own iPad (9th generation) simulator too. Run FirstFive (c), the timed
sweep (d), and UndoAtRest and LiquifyCadence (f) in Release on the iPad. The gate checks each xcresult's
destination and test IDs. InteractionHitch and EffectSwitchSettle stay in (a) for the simulator's artificial
render delay and layer picture counters.
Bench classes run on demand and playcheck has a separate run for simulator memory sampling.

```bash
# every run from the sha's own committed tree (a dirty tree is refused); the iPad unlocked and awake for (c), (d) and (f)
CONFIG=Release PAINT_TEST_ORIENTATION=landscape SHIP_EVIDENCE=full-ui \
  tools/sim-ship-test.sh <own-ipad9-sim-udid> full                                                                 # (a)
SHIP_EVIDENCE=playcheck tools/playcheck.sh <own-sim-udid> -configuration Release ONLY_ACTIVE_ARCH=YES                 # (b)
CONFIG=Release IPADTEST_ALLOW_UI=1 SHIP_EVIDENCE=firstfive tools/ipad-test.sh \
    -only-testing:PaintSoftwareUITests/FirstFiveMinutesUITests                                                     # (c)
# (d) In Bash, from the candidate tree. Use a fresh detached checkout of the installed source.
(
  set -e
  installed=$(python3 tools/ship-sweep.py)
  base="$HOME/PaintWork/PaintApp-sweep-${installed:0:8}"
  export SHIP_DIR="$HOME/PaintWork/ship-$(git rev-parse --short=8 HEAD)"
  GRAPHIFY_SKIP_HOOK=1 git worktree add --detach "$base" "$installed"
  for run in main-1 base-1 main-2 base-2; do
    tree=$PWD
    if [[ $run == base-* ]]; then tree=$base; fi
    (cd "$tree" && CONFIG=Release IPADTEST_ALLOW_UI=1 SHIP_EVIDENCE="sweep/$run" tools/ipad-test.sh \
      -only-testing:PaintSoftwareUITests/ToolLatencyUITests -only-testing:PaintSoftwareUITests/HideSceneUITests)
  done
  git worktree remove "$base"
)
CONFIG=Debug SHIP_EVIDENCE=fast-debug tools/sim-ship-test.sh <own-ipad9-sim-udid> fast                            # (e)
CONFIG=Release SHIP_EVIDENCE=fast-release tools/sim-ship-test.sh <own-ipad9-sim-udid> fast
CONFIG=Release IPADTEST_ALLOW_UI=1 SHIP_EVIDENCE=timed-ipad tools/ipad-test.sh \
    -only-testing:PaintSoftwareUITests/UndoAtRestUITests -only-testing:PaintSoftwareUITests/LiquifyCadenceUITests    # (f)
tools/ship-gate.sh <sha>          # one line per missing or red piece; "ship-gate: GREEN" and exit 0 only when all hold
```
An unresolved failure in (a), (e) or (f) passes only if `ship-<sha8>/known-reds.txt` lists the test with a `BUGS.md: <heading words>` the sha's
BUGS.md holds. (c) and (d) allow none. Delete the evidence folder once the build is superseded.
LiquifyCadence checks that live pictures appear during the drag and logs their cadence. Its stricter
100 ms benchmark remains opt-in with `TEST_RUNNER_PAINTAPP_BENCH=1`.

**Sweep rules for (d)**

1. Run the original 5000² scenes on the candidate and the installed build. The preflight and gate read
   `LAST_SOURCE_SHA` from `~/.config/paintapp/resign_state` and check both fixtures against the ones run
   on Dec 11. Only the isolated test app runs. If a run fails, stop and investigate before retrying.
   Keep the detached tree for that investigation and remove it after the sweep. Never run the old
   5e5bf15a graft again on the iPad. Both attempts failed both tests.
2. All four runs must pass on the same iPad and OS in the order above. Require the two build-stamped
   tables and all 46 steps each time. Missing, duplicate, wrong, never-shown or refused rows block shipping.
   The gate prints seconds to the correct picture for each step. Compare against the installed pair and
   independently against each usable Dec 11 pre-scheduler pair. For either comparison, a row blocks if
   the candidate is slower in **both** pairs by more than the largest of 0.25 s and either build's spread.

**Historical coverage.** `tools/ship-sweep.py` preserves both original readings from the iPad 9 for every
step, recording the outcome where a picture failed. Of 46 steps, 24 have two correct readings. The following
22 are compared only to the live installed build. Report these gaps with the results.

| Table | Steps without a pre-scheduler pair |
| --- | --- |
| TOOLSCENE | pen-stroke, pen-undo, eraser-cut, eraser-erase, fill-tap, move-lift, move-drag, move-done, move-undo, liquify-drag, other-layer-stroke, frame-previous |
| HIDESCENE | hide-layer, hide-grade, redo-hide, opacity-down, blend-multiply, blend-normal, effect-off, effect-on-undo, reorder, reorder-undo |

**Other gate rules**

3. *His Photos are never touched.* `tools/ship-skips.txt` declares the tests that write to or read the Photos library
   (ToolPanels' frame and video export, the BrushMenu photo tip), each with its reason; `tools/ipad-test.sh` skips them
   on every iPad run. (a) requires executed = static − declared skips and refuses a run that executed one. Nothing else
   may be skipped.
4. *Harness-only commits keep the evidence.* Evidence made on an ancestor of the sha holds when
   `git diff --quiet <ancestor> <sha> -- PaintSoftware/` shows the app's sources unchanged (first-parent line). The gate
   reads every such ancestor's `ship-<sha8>/` folder, nearest first, and says which pieces it took from an older sha.
   For (a), the tests, project settings, selector and exclusions also have to match. The first ship with the
   split needs fresh (a) and (f) evidence. After an app edit, run (b)–(f) on the new app. Only (a) can use the
   focused rerun below.

### After a full UI failure (owner, Dec 11)

Keep the latest complete `full-ui` bundle and meta in the original ship folder. Triage the failures and commit
only their fixes. Review the entire diff from that run to the final candidate. For each edited Swift file list
**every** simulator UI class that covers it, including indirect users of shared helpers. This is a reviewer's
assessment. The gate checks the changed paths, the classes declared in edited test files and the actual test
IDs in both results. It cannot measure which classes exercise app code. If scope is unclear or unrelated work
landed, use a fresh full run.

Write `~/PaintWork/ship-<candidate8>/ui-rerun.txt` before the rerun. Use full commit IDs on the first line,
name the reviewer, list every failed class on the third line and then give one row per file. A plan for a fill
fix might look like this.

```text
<full-ui-sha40> <candidate-sha40>
reviewed-by <reviewer>
failed FillLiveAdjustUITests
PaintSoftware/Views/FillSettingsPanel.swift FillLiveAdjustUITests FillContainmentUITests
PaintSoftwareUITests/FillUITests.swift FillContainmentUITests FillLiveAdjustUITests FillUndoRedoUITests
```

```bash
CONFIG=Release SHIP_EVIDENCE=ui-rerun tools/sim-ship-test.sh "$UDID" rerun
tools/ship-gate.sh HEAD
```

Use one cumulative serial rerun for the final candidate. Every selected test must pass, with only the normal
Photos exclusions. A changed plan, skipped test, missing class, stale build or incomplete original run fails
the check. No rerun chains. The two commits may be identical for a clean isolated retry. The fix may edit
existing app or test Swift files and update BUGS, TODO, HANDOFF and SESSION_LOG. Merges, project or selector
changes, removed tests and other changes to the test tiers require a fresh full run. Keep both evidence folders
until superseded.

Then install:

### The install gate — playcheck (piece (b) of the ship gate)

On an iPad (9th generation) simulator of your own: it erases and boots the device, samples the
simulator's own `backboardd` and the app once a second (`tools/sim-footprint-sampler.sh`, `phys_footprint`
and the kernel's peak) and runs `PlaycheckGateUITests` — the owner's routine on a 5000² five-layer scene at
1080×810 — asserting after every phase `backboardd` ≤ 450 MiB and the app ≤ 1,165 MiB (derivations in the
test's header). `playcheck: GREEN` with exit 0 is the only pass; run through anything else the test fails.
It measures the processes the iPad kills, not a proxy (`LayerContentsCensus` stayed green while
`2891caad` crashed on Play).

```bash
source ~/.config/paintapp/.env      # KEYCHAIN_PASSWORD, SIGNING_IDENTITY, PROJECT_DIR, PROJECT_FILE, SCHEME
security unlock-keychain -p "$KEYCHAIN_PASSWORD" ~/Library/Keychains/login.keychain-db
BUILD_ARGS=(-project PaintSoftware.xcodeproj -scheme PaintSoftware -configuration Release
  -destination "platform=iOS,id=E3B83820-DF74-5042-B52B-0D5BA17E4877" -derivedDataPath build/DerivedData)
xcodebuild clean "${BUILD_ARGS[@]}" || exit 1
xcodebuild build "${BUILD_ARGS[@]}" -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration || exit 1
codesign --verify --deep --strict <path>.app || exit 1
EXP=$(security cms -D -i <path>.app/embedded.mobileprovision | plutil -extract ExpirationDate raw - -o -) || exit 1
EXP_EPOCH=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$EXP" +%s) || exit 1
if [[ $((EXP_EPOCH - $(date +%s))) -lt 3600 ]]; then
  echo "REFUSE: profile expires $EXP — expired or about to, do not install"
  exit 1
fi
tools/install-ipad.sh <path>.app      # runs tools/ship-gate.sh first; checks the stamp, codesign and expiry; updates resign_state
```
**A manual sign does not need the iPad** (it is registered with the team): a
`generic/platform=iOS -allowProvisioningUpdates` Release build mints the profile and `install` works with it
locked; naming the iPad as destination makes Xcode wait for an unlock. Only on *"Your team has no devices
from which to generate a provisioning profile"* name it and pass `-allowProvisioningDeviceRegistration`.
Check the expiry before installing (an expired profile is how "PaintApp is no longer available" recurred).
**No minimum-life floor (owner, 2026-11-16)** — install any verified build. The scheme's LaunchAction stays
Debug; `-configuration Release` is what ships (Debug is 62× slower on the alpha-mask path).
`~/PaintApp/deploy/deploy.sh` is retired (it installed `main` ungated; `tools/resign/install.sh` makes it refuse). The first `install` often fails with `NWError 54`; re-run. **`CoreDeviceError 1011` — run
`devicectl list devices` first:**
- **`available (paired)`** → stale tunnel: `xcrun devicectl device info details --device <UUID>`, then
  `install` succeeds.
- **`unavailable`** → asleep, locked or off the network (`info details` answers from cache with a stale
  date); nothing here fixes it — say so, do not retry. Never pass the device by name (columns shift on the
  space in "Kevin's iPad"); use the UUID.

**Auto-resign** ([docs/RESIGN.md](docs/RESIGN.md), `tools/resign/`): *sign* (Mac only) and *install* (iPad
only) are separate stages over `~/.config/paintapp/resign_state`. Sign: when the newest profile is expired
or within 1 h, build Release for `generic/platform=iOS` (fetch best-effort, never downgrading the installed
source), verify, stage in `~/PaintWork/device-*`. Install: whenever the iPad is listed available, install
the staged build and promote it to `LAST_*`. A user LaunchAgent ticks every 5 min; the root LaunchDaemon
hourly, arming `pmset` wakes around expiry. The owner is notified only when he must act. It advances to new code only
when that sha's ship gate is green (`ship_gate_green`; the pinned `~/.config/paintapp/bin/ship-gate.sh`). After a
**manual** install `tools/install-ipad.sh` updates all four `LAST_*` fields together, never before the install succeeds
(the sha must be in `PROJECT_DIR` first). The pinned gate loads `ship-test-selection.py` and `ship-sweep.py` beside it. Change the scripts in git, run `bash tools/resign/test-resign.sh`, then
`tools/resign/install.sh` to pin it. Log: `~/.config/paintapp/resign.log`.

Simulator testing runs locally — the Tailscale/SSH `deploy/mac/*` scripts are for the Windows machine.

**Physical-device UI harnesses own every gallery fixture they create.** Create a uniquely named test
folder and scenes at setup, record their exact project IDs/paths, and in teardown/finally (including after
a failure) move only those to Trash through the gallery UI, then verify a fresh ProjectExport inventory.
Never run a reset-heavy simulator-base harness on the owner's iPad; preserve real settings and brush and
palette libraries. No product cleanup hook; never delete unowned or general-named scenes.

**Performance A/B on the iPad — `tools/ab-ipad/ab-ipad.sh <branch-tree> <base-tree>`** (TODO (18)). It builds both
trees in Release as the fixture app `Starg.PaintSoftware.ab18` (its own container: the owner's app, library and
settings are never touched; only the fixture is ever uninstalled), runs PlaybackProbe at 5000² × 5 layers in each
mode with base and branch interleaved, and `summarize.py` writes the axis table. The probe patches beside it are
scratch fields cut against TODO (18)'s commits — refresh them when they stop applying. Bracket a run with
`inventory.sh before` / `after` (the owner's read-only gallery index) and compare. Counts must mean the same in
both builds: a refusal at an ask base never made is reported apart, not added or hidden.

## Action recorder — get the bug off the owner's iPad instead of guessing at a simulator

`PaintSoftware/Debug/ActionRecorder.swift` turns the owner's four-second reproduction into one greppable
JSONL file (touches with pencil-vs-finger type and hit target, recognizer transitions, canvas decisions,
model changes, one clock). **Reach for it before spending runs reproducing something you can't.**

- **On**: Settings → **"Record My Actions"**, reproduce, **"Stop Recording"**. The **flight recorder is
  always on** (last 90 s in memory), saving `flight-*.jsonl` when `CanvasTouchAudit` finds the canvas not
  answering a hand (trigger `canvas`; `canvasMiss` names every recognizer then not at rest) or on Settings →
  **"Save Last 90 Seconds"** (cost: PERFORMANCE.md §23).
- **Where**: `Documents/Recordings/recording-yyyyMMdd-HHmmss.jsonl` (and `flight-…`), with Share/Delete in
  Settings. Pull over the cable:

  ```bash
  xcrun devicectl device copy from --device E3B83820-DF74-5042-B52B-0D5BA17E4877 \
    --domain-type appDataContainer --domain-identifier Starg.PaintSoftware \
    --source "Documents/Recordings/<file>" --destination ./<file>   # a bare ./ fails (Dec 9)
  ```
- **His projects are not in the app container** (Dec 9): he chose Files' *On My iPad → PaintApp* (a bookmark,
  `ProjectLocation`), which devicectl cannot read and the app's own `Documents/Projects` is empty. Never ask him for a
  package: a recording carries the whole document at its start plus every edit (owner, Dec 9: *"the recorder failing to
  accurately recreate what I did is a recorder failure, not a problem on my end"*).
- **Manual recordings include artwork and imported media.** Share accordingly. Wait until the recording
  appears in the list. The automatic flight ring has no project payload. Rebuild a manual recording using
  `tools/recording-project.py recording-….jsonl restored.paintproj`. Give `--revision 0` for the opening scene
  or `--revision N` for committed edit N, including undo and redo. The default takes the last committed edit.
  The output folder must be new. Each revision applies changed project files and removals. The command
  verifies file digests and the final revision count. It refuses a truncated or incomplete take. A completed earlier revision still works.
  Uncommitted gestures and transient selections remain action events. Drawings have the normal project
  save precision. Project capture stops after four outstanding writes or one eighth of initial free storage,
  marks the first omitted edit with `projectIncomplete` and reports the gap in Settings when the writer closes.
  A new manual recording can start once the previous file closes. Audio is stored once per continuous
  use of a source, and a sound held only by Undo at the start stays out of the recording.
- A tap on SwiftUI chrome records `"target": null` (no accessibility client on the iPad); canvas and timeline
  touches record fully — use `hitClass` and the next `model` line (`WindowEventTap.resolveTarget`'s doc comment has the
  measurement); record under an XCUITest runner to name every element.

`tools/recording2xcuitest.py <file>.jsonl` drafts an XCUITest from a recording (the tedious 90%; it does
not compile untouched) and refuses to downgrade a pencil touch to a finger, since XCUITest cannot
synthesise a pencil.
