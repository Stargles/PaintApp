# Hide's bake (tmp/dec23-hidebake) — worker notes, deleted before merge

**1. Goal and done-bar.** After a hide, the bake plans its strips in the room it really has and no frame is deferred:
walks well under 200 in the reproduced order (269 before; the limit stays 200), zero deferrals and refusals, every frame the
unstriped composite, a touch's reserve never taken, counts equal in Debug and Release, mutations red, BUGS.md entry deleted.

**2. State.** Cut from 5941619a (sharp zoom); do not rebase, the orchestrator moves the commits. Own commits: everything after
5941619a. Kevin asked mid-task for a checkpoint and handoff, so work stopped after the probe. Nothing is running; the
simulator is deleted. Evidence, `run.sh`, `probe.log`: `~/PaintWork/dec23-hidebake`; probe code: `probe-tree.patch` there.
- Committed: the room rule (708b48e9 reapplied), `FrameBaker.topUpRing` skipping pending frames, four tests, one extended.
- **Never built as committed** (only with the probe's extra lines) and **none of the new tests has run**. No Release build, no
  regression classes, no mutations.

**Edited files** (`git diff 5941619a`)
- `Engine/FrameBaker.swift`: `topUpRing` skips pending frames (the holder's fix); `stripPlan` asks the new room, its own pictures kept out.
- `Engine/MemoryBudget.swift`: `roomForLaterWork(keeping:)` is what an R3 admission grants, less the reserve; `chosenLocked` split
  out of `victimsLocked` so counting and taking share one order.
- `Engine/VectorRenderCache.swift`: `entries(of:)`, the pictures a job draws from. `Engine/StripedComposite.swift`,
  `Services/PixelOps.swift`, `BakeCostBench.swift`: callers of the room, now a function.
- `BakeStripWalkLogicTests`: the hide scene as a helper, the 269 reproduction, the app's ring, another frame's picture as room.
  `MemoryBudgetLogicTests`: room told = room granted, reserve kept. `FrameBakerLogicTests`: no stale read. `BUGS.md`: the finding.

**3. Decisions and why**
- The ring's read-ahead skips frames waiting to be re-baked: the key it has for them names the file from before the edit,
  which nothing asks for. The bake reads each frame into the ring as it lands, so nothing is lost.
- `BakeStripWalkLogicTests`' old ring charges each frame twice (its entry and its pixels' grant) and is `.soon`; the app's
  (`CanvasManager.makeFrameBaker`) is `.unlikely, charged: false`. Kept for the two old-ring tests, which it makes harsher;
  the third test uses the app's ring.
- Byte for byte is asserted with the app's ring; two channel steps with the old ring, where a frame may be walked in bands
  (the standing limit of `testWithNoRoomForTheCelsPictures…`).
- An answer's reserve: `testTheRoomForLaterWorkIsWhatLaterWorkIsGranted` takes all the room as R3, then asks the reserve as R1.

**4. Dead ends.** By reading, none of these holds an evicted layer picture: the store's write and its encoder lanes (synchronous,
and they hold the composite), the GPU upload cache (textures, keyed by value), the recipe (let go before the copy), the ring.
The cold bake evicts four pictures under the same plan and is not refused, so no autorelease pool holds them either.

**5. What the probe proved** (Debug, 96 cases: 3 runs each of room rule x read-ahead x ring x mask x backend; every frame landed)
- **The holder is the ring's read-ahead (R2).** After the edit it read frames 1 and 2 from their files of the document before it
  (`DIAGRING … reads frame 1 pending true`); the landed frame took the room the re-bake had just planned to the last byte, and a
  strip asking 2,148 KiB found 30 (`MetalCompositor:694`). Not the previous frame's write: `StripedComposite:437` holds one frame.
- Walks of the hide's bake, Metal / CoreGraphics, and deferrals:

| room rule | read-ahead of old frames | test ring, mask gone | test ring, mask kept | app's ring |
|---|---|---|---|---|
| old | read | **269** / 66, 0 deferred | 110 / 66, 0 | 65-73 / 45, 0 |
| new | read | 65 / 42-45, 5 of 6 deferred | 62-65 / 45, 5 of 6 | 6 / 6, 0 |
| old | skipped | 65 / 45, 0 | 73 / 45, 0 | 62-65 / 45, 0 |
| **new** | **skipped** | **34 / 24, 0** | **34 / 24, 0** | **6 / 6, 0, byte for byte** |

- So the stale read-ahead alone also causes the 269; the room rule then takes 65 to 34, and to 6 with the app's ring.
- **Open, not reproduced:** a plan leaves no slack, so any R1/R2 work that takes room mid-bake (reading ahead clean frames while a
  neighbour is re-baked) can still defer a frame once. At the refusal R3 also evicted the frame's own three pictures, which the
  strip still held, so it freed nothing; the retry walks them again.
- CoreGraphics bands under the old rule differ from the whole composite by 3 channel steps, not 2 as that test's text says.

**Debug run `debug1`** (cut short for usage, bundle = commit plus unused mutation switches; logs `debug1-*.log`):
```
logic: passed 286 failed 0
ui: passed 0 failed 0
BAKEFIRSTTRY | metal HideBake(frames: 3, coldBaked: 3, coldDeferred: 0, hideBaked: 3, hideDeferred: 0, refusals: 0, walks: 6, mostChannelSteps: 0
BAKEFIRSTTRY | coreGraphics HideBake(frames: 3, coldBaked: 3, coldDeferred: 0, hideBaked: 3, hideDeferred: 0, refusals: 0, walks: 6, mostChannelSteps: 0
BAKEFIRSTTRY | metal HideBake(frames: 3, coldBaked: 3, coldDeferred: 0, hideBaked: 3, hideDeferred: 0, refusals: 0, walks: 34, mostChannelSteps: 2
BAKEFIRSTTRY | coreGraphics HideBake(frames: 3, coldBaked: 3, coldDeferred: 0, hideBaked: 3, hideDeferred: 0, refusals: 0, walks: 24, mostChannelSteps: 2
BAKEFIRSTTRY | metal HideBake(frames: 3, coldBaked: 3, coldDeferred: 0, hideBaked: 3, hideDeferred: 0, refusals: 0, walks: 34, mostChannelSteps: 2
BAKEFIRSTTRY | coreGraphics HideBake(frames: 3, coldBaked: 3, coldDeferred: 0, hideBaked: 3, hideDeferred: 0, refusals: 0, walks: 24, mostChannelSteps: 2
```

**6. Gotchas.** The bundle in `build/` holds the switches: `mut.sh Debug` runs the mutations on it with no build
(`mutate.py` puts them back). Rebuild from the commit for Release; `all.sh <tag> <config>` builds and runs every class. `run.sh` with any argument starts a run. The probe's picture comparison costs ~8 s a case in Debug.

**7. Next step.** Build and run the changed classes, then the rest, then Release (check `ps` for another Release build first):
`BUILD=1 ~/PaintWork/dec23-hidebake/run.sh debug1 Debug BakeStripWalkLogicTests MemoryBudgetLogicTests FrameBakerLogicTests
FrameBakeStoreLogicTests BakeInvariantLogicTests BakeQueueLogicTests BakeTileReuseLogicTests SchedulerLogicTests
DecodedFrameRingLogicTests StripedCompositeLogicTests StripedCompositeMetalLogicTests BakeWiringLogicTests
LongEditSessionMemoryUITests HideSceneUITests`. Mutations: `roomForLaterWork` back to charged entries only (budget, other-frame's-picture and app's-ring tests red; not the 269
test, which the skip alone clears); drop `!bakeQueue.isPending(frame)` (ring test red, hide tests red 5 runs in 6); drop `outsideTheReserve` (budget test red).
