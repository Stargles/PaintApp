# NOTES — TODO 15 stage 4 (Edit band across layers)

## 1. Goal and done-bar
With the Select panel "All Layers" on, Colour/Brush/Size/Opacity restyle the ink in the loop on every taken
vector layer: same live preview (one held window per taken cel), ONE undo step, commit on release. Raster
layers untouched (test says so). Edit Text/Gradient/Fill stay hidden while spanning (Fill = open owner question).
Done bar: logic tests mutation-tested, cold-start landscape XCUITest (two vector layers, Colour+Size, pixels, one
Undo) + screenshot, fast tier Debug+Release reconciled, check-ui-* clean, pbxproj dup check [], playcheck GREEN
(Release, own iPad 9 sim). Then: TODO 15 text lists only Fill; delete NOTES.md; rebase; delete sim+evidence; do NOT merge.

## 2. State
Worktree ~/PaintWork/PaintApp-dec3-selall4, branch tmp/dec3-selall4. Sim udid in ~/PaintWork/selall4.udid.
Evidence ~/PaintWork/dec3-selall4-evidence/. See git log for commits.

## 3. Decisions
- HeldEdit.celContent now carries [LiveCelContentEdit]; liveCelContentEdit singular is gone (liveCelContentEdits,
  liveCelContentEdit(onLayer:)); hostLayerID -> hostLayerIDs. Single-cel callers (gradient) go through
  beginElementEdit/holdElementEdit/recordElementEdit wrappers over the multi versions.
- Spanning edit refuses whole if any taken vector cel is a generated in-between (as Clear does).
- Spanning drag ends only when the frame changes, not when the active layer changes.
- Brush = one press, compound undo; no live preview needed.

## 4. Dead ends
(none yet)

## 5. Open
(none yet)

## 6. Gotchas
- New tests live in existing SelectionLayerScopeLogicTests / SelectionLayerScopeUITests: no pbxproj change.

## 7. Next step
See last commit message; build-for-testing then run SelectionLayerScopeLogicTests.
