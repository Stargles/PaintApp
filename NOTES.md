# NOTES — TODO 15 stage 3 (+4), tmp/dec3-selall3

## 1. Goal and done-bar
Select panel switch "All Layers": stage 3 = Copy merged (ruling 3), Duplicate / To New Layer one new layer per source
layer as one undo (ruling 2), each un-hidden in SelectPanel once it works; stage 4 = Fill / Edit / editObjectTabs work
across layers if the meaning is plain, else stay hidden with a reason. Done-bar: logic tests mutation-tested; cold-start
landscape XCUITest + screenshot looked at; fast tier Debug+Release with totalTestCount vs static `func test` count;
check-ui-identifiers/helpers clean; pbxproj dup []; tools/playcheck.sh GREEN Release on own iPad 9 sim. No merge.

## 2. State
Branch tmp/dec3-selall3 off origin/main 4c562bf0. Code committed (58abf887 + test commits). Own sim
dec3-selall3-ipad9 (UDID in ~/PaintWork/dec2-selall-evidence/udid3.txt); evidence ~/PaintWork/dec3-selall3-evidence.
New: PaintSoftware/Models/CanvasManager+SpanningSelection.swift (pbxproj by hand, 4 lines): `copySpanningSelection(thenClear:)`
(Copy/Cut), `beginSpanningTransfer(.duplicate/.moveToNewLayer)`, `finishSpanningTransfer`. Changed: SelectionModels.swift
(`commitRasterTransfer` extracted from moveSelectionToNewLayer; entry branches; `selectionTargets(onlyLayers:)`),
CanvasManager+LassoMove.swift (`recordVectorTransferInsertion` split out of insertPreparedVectorSelectionLayer;
`VectorFloat.onlyLayerIDs`; `beginSpanningMove(only:)`), CanvasManager.swift (`spanningActions` lane), SelectPanel (Copy,
Duplicate, To New Layer shown while spanning). Tests: SelectionLayerScopeLogicTests 19 (9 new, mutations red),
SelectionLayerScopeUITests 4 (3 new; all pass).

## 3. Decisions and why
- Copy composites walk.tree (region) or the taken leaves' copyContribution (tapped set) via FrameRecipe off main; crop = loop bbox
  (as single Copy); no native vector payload (a merged picture has no one layer's elements).
- Cut spanning = merged copy, then Clear across layers in the landing (refuses whole on a derived in-between).
- Transfers cut in LAYER space (like single To New Layer), new layer directly above its source in the same folder.
- Duplicate lifts the copies through beginSpanningMove(only: newIDs), so the drag is its own step (vector Duplicate precedent).
- One lane `spanningActions`: a second tap while busy is refused (LatestWins would otherwise replace the first job).

## 4. Dead ends
- UI test: visibility toggles are undo steps; Undo after toggling undoes a toggle. Undo/Redo checked before toggling.

## 5. Live hypotheses and open problems
- Stage 4 not built: Fill ambiguous; Edit band needs multi-cel live edit (`liveCelContentEdit` single window); object tabs not plain.
- Tapped-set Duplicate across layers leaves copies unlifted. Not tested: derived in-between refusal, folders, transformation layer.

## 6. Gotchas
- Test target is not MainActor: wrap manager calls in MainActor.assumeIsolated. New app source files must go in the test target's
  Sources too (pbxproj). xcodebuild + simulator need dangerouslyDisableSandbox.

## 7. Next step
Gates on the final bytes: fast tier Debug then Release (docs/TESTING.md command, own UDID, simlock), playcheck Release, then
delete NOTES.md, rebase, report.
