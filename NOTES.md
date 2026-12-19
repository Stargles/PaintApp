# TODO 40 · Path (Dec 19)

1. Goal: keep Path visible, dimmed off a span, suppress the previous top tool and give it the next stroke on one tap.
2. State: tmp/dec19-path rebased on 60d6107a, tests f9862ede, fix 2098bb34. The native lane was granted
   by root after V5. Evidence incl. the private UDID and run helper in ~/PaintWork/dec19-path. Debug build with -jobs 2.
3. Decisions: Path borrows a stroke tool as before, active only with a span. Returning to the in-between
   resumes it until an explicit tool pick. Reuse Interpolate's existing two or three rows, no extra card height.
4. Dead ends: XCUIApplication screenshots clip landscape on this runner. Use XCUIScreen.main.
5. Reproduced all three reds in red.xcresult. Workflow lost Path on a plain drawing, Playcheck still saw brush
   selected after Path, and logic found the previous eraser could not be picked again.
6. Gotchas: Liquify counts as paintsOnCanvas. Tests stop on first failed assertion. Playcheck's memory
   method needs tools/playcheck.sh (~/PaintWork/dec19-path/run gate). Simlock and buildlock via run.
7. Next: check green.xcresult, export attachments for visual review. Mutate the fix and restore. Run
   ~/PaintWork/dec19-path/run focused $(cat ~/PaintWork/dec19-path/classes) and gate, check UI scripts,
   remove the completed Path ask in TODO 40, and delete NOTES before integration. No merge or install.
