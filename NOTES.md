# NOTES (TODO 19 worker, temporary)
1. **Goal/done-bar**: HSL beside HSV everywhere HSV is; reuse HSV path; TODO 17 masking rule; logic tests (mutation-tested), cold-start landscape UI test (adjustment + effect vector layer, lightness case distinguishes HSL from HSV), fast tier Debug+Release reconciled, check-ui scripts, pbxproj dup `[]`, playcheck GREEN Release own iPad 9 sim. Delete NOTES.md + TODO 19 in last commit, rebase, do NOT merge.
2. **State**: branch tmp/dec3-hsl in ~/PaintWork/PaintApp-dec3-hsl; code + tests written, not yet built. Evidence ~/PaintWork/dec3-hsl-evidence/.
3. **Decisions**: `HSVShift.colorModel` (.hsv/.hsl) field, not a new Effect case (one family; persisted ids "hsvShift.*" unchanged). Third knob `value` = Lightness, 0...2 identity 1 (below 1 scale to black, above 1 lift toward white: l+(1-l)(v-1)). ColorMath.rgbToHSL/hslToRGB built on HSB. EffectParams.colorModel appended (size 268->272). Catalogue gets a second row "HSL Shift"; isCurrent compares colorModel. Absent colorModel decodes .hsv; unknown throws.
4. **Dead ends**: none yet.
5. **Open**: none.
6. **Gotchas**: build from outside ~/Desktop, sandbox disabled; wrap runs in tools/simlock.sh.
7. **Next**: build + run HSLShiftLogicTests on own sim.
