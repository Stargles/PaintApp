# NOTES — tmp/dec7-pcmem (playcheck red on the app memory gate)

## 1. Goal and done-bar
Playcheck (`tools/playcheck.sh <udid> -configuration Release ONLY_ACTIVE_ARCH=YES`) GREEN twice with idle % logged; the
cause fixed within the budget (never a smaller output, RENDER §2.12); a logic test, mutation-checked; Debug gate on the
touched classes (executed = static); BUGS/PERFORMANCE updated (MEASURED/INFERRED); simulator and NOTES.md deleted; rebased
on origin/main; pbxproj dup-id check. Do NOT merge. Report to the parent session (local_67cea0ce…).

## 2. State
- Worktree `~/PaintWork/PaintApp-dec7-pcmem`, branch `tmp/dec7-pcmem`. Commits: e99f80b1 (census: `overdrafts:` keyed by
  site; `gapBy:` = who held the budget at the footprint's peak; playcheck prints `gapBy=`), 8a78159b (the fix + test).
- Simulator `dec7-pcmem` = UDID in `~/PaintWork/dec7-pcmem-evidence/udid`. Evidence: `~/PaintWork/dec7-pcmem-evidence/`
  (`base1*` main, `diag1*` main + census fields, `fix1*` the fix; `*.idle` = CPU idle at start/end).

## 3. Decisions and why
- Measured, main b3e483a1: effect phase 1,391 MiB (base1, 67 % idle), 1,260 (diag1, 58 % idle); gate 1,165. At the
  footprint peak (diag1 gapBy) held 1,292 of 888: LayerPicture 476, PixelOps:662 204, the old pair StripedComposite:206 190,
  MetalCompositor 156+62 (GPU — not in the simulator's footprint), StripedComposite:397 95 (assemble's frame), onion 46.
- `PixelOps:662` = `rasterizeUncached`'s `drawImage(size: bounds.size)`: each strip drew every cel's 31 MiB band out of its
  standing whole picture; the answer (live pair, R1) held its frame, so each was granted past the budget `[holds]` (14×).
  Fix: windowed + standing vector-only picture → `CGImage.cropping` of the memo, kept: false (zero bytes). Upload cache is
  safe: `MetalCompositor.UploadCache.Key` carries the band.

## 4. Dead ends
- Census fields alone (budget/peakBy) do not show the footprint peak's holders — hence `gapBy:`.

## 5. Open
- After the fix, remaining overdrafts: MetalCompositor:694 working (159 ×15) and :696 readback (31 ×15) asked while the pair
  holds its frame; VectorLayer:7012 95 pastPeak ×21. If still red: the pair's striped composite should admit its peak once
  (SCHEDULER rule 5) instead of asking per strip while holding.

## 6. Gotchas
- A Release playcheck build takes 25–40 min on this loaded Mac (0–60 % idle). Editing sources during its build is unsafe.
- `textureBudgetBytes` = physical/16 capped 768 MiB: the simulator plans strips with the Mac's 768, the iPad 9 with 183.

## 7. Next step
Read `~/PaintWork/dec7-pcmem-evidence/fix1.out`; then the Debug gate on BakeStripWalkLogicTests, StripedCompositeLogicTests,
CompositorParityLogicTests, MaskParityLogicTests, MemoryBudgetLogicTests (own simulator, simlock).
