# Hide's bake (tmp/dec23-hidebake) — worker notes, deleted before merge

**1. Goal and done-bar.** After a hide, the bake plans its strips in the room it really has and no frame is deferred:
walks well under 200 in the reproduced order (269 before), zero deferrals and refusals, every frame the unstriped
composite's bytes, a touch's reserve never taken, Debug and Release counts equal, mutations red.

**2. State.** Cut from 5941619a. Working tree holds the room rule (708b48e9 reapplied), `topUpRing` skipping pending frames,
the tests, and temporary probe code: every line marked DIAG-TEMP plus `|| Self.diagStale` in `topUpRing` must go before
a commit. Evidence and `run.sh`: `~/PaintWork/dec23-hidebake`.

**3. Decisions and why**
- Skip pending frames in the ring's read-ahead: their file is of the document before the edit. The bake itself reads
  each frame into the ring when it lands, so nothing is lost.
- The tests' ring (`DecodedFrameRing(byteBudget:)`) charges each frame twice (its entry and its pixels' grant) and is
  `.soon`; the app's is `.unlikely, charged: false`. Kept for the old tests (harsher); a third test uses the app's.

**4. Dead ends / ruled out by reading.** Store write: synchronous, holds the composite, never a layer picture. Encoder lanes:
synchronous. GPU upload cache: holds textures, keyed by value, no image. The recipe: let go before the copy. The ring: never a
layer picture. Autorelease pool: the cold bake evicts four pictures under the same plan and is not refused (diag3.log).

**5. Hypothesis under test.** The missing room is no evicted picture: it is a decoded frame the ring's read-ahead (R2)
reads during the bake, of the old document. `testDiagProbe` proves or refutes it.

**6. Next step.** `BUILD=1 ~/PaintWork/dec23-hidebake/run.sh probe Debug BakeStripWalkLogicTests/testDiagProbe`
