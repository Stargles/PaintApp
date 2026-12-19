# Dec 19, serial fast test — 3D parked render

1. Owner's queue entry at tmp/dec19-red-plan:TODO.md. Root owns TODO and HANDOFF. Scope is the repeated 20 s wait in Scene3DLayerLogicTests, including a real failure before any production edit. No retry, skip or changed deadline. Do not merge A5 here.
2. Base a6fa2e45, tmp/dec19-parked test-only 9ccd9980. No builds or device. Native lane permission pending from root.
3. Both dec19-batch{2,3} Debug and Release logs or summaries show only the 20 s wait in this method. The required two renders and the opposite priority test passed in those runs. Alone, the original test passes. The duplicate delivery issue in BUGS.md Dec 8 is adjacent.
4. Likely cause. FrameBaker observes Scene3DPictures.landed on OperationQueue.main. Even an earlier test dropping its baker without close leaves the block token registered. The worker posting the notification waits synchronously for main while main waits on answerDone. Hold a genuine listener in the same document and park from checkpoint one.
5. Next. After lane grant, bash ~/PaintWork/dec19-parked/run.sh red Scene3DLayerLogicTests/testAnAnswerNeverWaitsOnTheBakesParkedRender. Verify the 20 s assertion alone fails. Then use a lifetime-bound async landing on main. Preserve retry of failed frames. Commit before mutations. Check both losing bypass and losing retry.
6. Verify. bash ~/PaintWork/dec19-parked/focused.sh green. Check IDs, guard scripts, and inspect the 1080x810 landscape screenshots after reopen, Done and frame 6. Remove own UDID recorded in ~/PaintWork/dec19-parked/udid, tell root.
7. Constraints. One native job only and only after root grants it. No push, merge, physical iPad, full UI, fast tier or playcheck by this worker. No usage tool available in this session.
