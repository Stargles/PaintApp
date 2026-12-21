# NOTES — dec19-timing (Interpolate Timing slider reports)
Goal: decide whether "Timing misses the first drag cold" and "stops short of the middle" (BUGS.md, tmp/dec19-red-plan)
hit a finger or only XCUITest; fix whichever is at fault. Done = verdict + test helper that reaches its target, checked.

State: branch tmp/dec19-timing. Evidence ~/PaintWork/dec19-timing/{first,control}-data (per-touch traces), *.log OBS lines.
Verdict (MEASURED, iPad 9 sim iOS 26.5): the native UISlider ignores the first ~12 pt of a slow drag (~40 pt fast; 8 pt drag:
nothing) then moves value by finger/bounds width (402 pt), not /thumb travel (365). Same on Fill's Gap Closing slider (no
canvas work) => system slider, not the app. App's held t == UISlider.value on every tick; event lag 7-35 ms; cold == warm.
Change: test-only. InterpolationOwnerKeysUITests uses adjustSlider (checks the landing) instead of XCUIElement.adjust;
slideFromTheStart's slope/first guess scale with slider width (was tuned to the 90 pt opacity slider).
Dead ends: none. Gotcha: report.py skips touches with no interpolation (stored<0) — read control-data by hand.
Open: whether a real finger hits the same dead zone (recorder lacks UISlider.value per touch).
Checked (Debug, disposable iPad 9 sim): testTimingDragHeadTurn passed; BlendModesAndCompositorUITests/testFadingAndMerging...
(90 pt opacity via slideFromTheStart) passed; temporary reach probe: XCUITest adjust missed 7/8 targets by >0.005,
adjustSlider hit 8/8 (2-25 s each). Next: none in this lane; BUGS.md wording is the orchestrator's.
