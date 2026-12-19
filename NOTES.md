# TODO 40 · Path (Dec 19)

1. Goal: the Interpolate card always carries Path. Taking it clears the previous top tool's blue highlight.
   Returning to a paint tool takes one tap and gives the next stroke back to that tool.
2. State: tmp/dec19-path on f1809c79, tests only in 369cd619. No simulator created or tests run.
   Waiting for root's explicit lane grant after launch pilot and V5. Evidence folder ~/PaintWork/dec19-path.
3. Decisions: reuse the existing cold-start workflow, Playcheck owner drawing and logic test. Hand back to
   TopToolbar's existing isToolHighlightSuppressed and first-tap handling. No new mode or storage.
4. Dead ends: none. No product edits before reproducing on native tests.
5. Hypothesis: Path is inside Timing's activeRecipe check. isDrawingGuide does not suppress the brush in
   TopToolbar, and switching tools never clears it. Reuse selectedTool.didSet before its equality guard
   (a tap on the same tool must clear Path too). Ensure the Fill → pen fallback happens before arming.
6. Gotchas: Liquify counts as paintsOnCanvas but tests selectedTool without highlight suppression on tap.
   Guides need a span from guideSpanAtPlayhead, so keep Path visible without a span and avoid lost ink.
   Check the non-span state with root. Playcheck's second method needs tools/playcheck.sh real gate.
7. Next: only after lane grant run ~/PaintWork/dec19-path/run red from this tree. It wraps builds/tests
   in buildlock/simlock and uses a private iPad 9 simulator. Read xcresult and look at screenshots.
   Reproduce both symptoms before fixing. Commit fix, mutate, restore, run focused classes and gate,
   check both UI scripts, update spec and TODO 40, remove NOTES before integration. No merge or install.
