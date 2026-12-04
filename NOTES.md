# TODO 21b worker notes
1 Goal/done: recorder gaps (bake bars all frames; lasso/Move selection; per-cel element counts; undo stack; Rasterize alert as model event); completeness tests; recording-scene.py prints them. Done = fast tier + SceneRecordingLogicTests + SceneRecordingUITests green, commit on tmp/dec4-21b, no merge.
2 State: code+tests+reader written; SceneRecordingLogicTests 14/14 and SceneRecordingUITests green; sample in evidence/scene-output.txt. Evidence ~/PaintWork/dec4-21b-evidence, derivedData build/DerivedData.
3 Decisions: all in Debug/SceneRecording.swift (no pbxproj edit); element counts read off-main under canvas lock; selection counts via elementIDs off-main; 2s tick re-snapshots (strokes publish nothing).
4 Dead ends: none. 5 Open: none yet.
6 Gotchas: xcodebuild needs sandbox off; TODO 18 worker uses sim dec3-s18-s5.
7 Next: fast tier log evidence/fast.log (TESTING.md command) via tools/simlock.sh.
