# TODO 40, Dec 19, Hard Interpolation Test 1

1. Scope. Smooth a genuine jump in the real turn with measured evidence, tested in both directions and against both profiles. No new gaps, motion or speed loss. Task recorded on tmp/dec19-red-plan, TODO 40. Root owns lane and merge.
2. State. Based on tmp/dec19-fingers 05f9fe09. No product changes or native runs. Evidence ~/PaintWork/dec19-turnpolish. Nothing running.
3. Decisions. Analyze actual 101 poses from dec19-transition/fade-ownerHeadTurn.json as vector center lines. At 54→55%, strokes C67 and C69 (343 px total) pop on at a point 41 px from earlier ink. At 44–46% one arm of A90/91 has vanished, but the other hangs. Treat unsupported corners together. Reuse the long-mark cutoff 4h, reach 4h and midpoint registration tolerance 1.5h. Protect long shared stretches by arc coverage.
4. Dead ends. Pen sample density alone does not explain the jump. Fading a lone new strand like C55 detaches it from C54 (fringe.png). Weak support alone removes the shared A95 on the second profile or leaves fragments on C126 on the first.
5. Live. Verify corner evidence survives a reversed solve. Test the real posed strokes and challenge a shared side. UI target near x1165 y425 at 57% with the dock hidden. Match the rendered strips in both directions and compare every profile pose.
6. Gotchas. Prior m-*.json files are from older matches. Inspect only poses in the fade-*.json and the new native runs. The standalone probe must exclude DrawingCorrection which needs app types. Keep builds under buildlock and tests under simlock. No usage tool available.
7. Next. Prepare red checks. After root grants the single native lane, run the standalone probe and simulator tests from this worktree. No device, merge or push.
