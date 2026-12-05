# Session Log

Session 53 — 2026-11-18: Live vector eraser off main (6125 → 265 ms sim), main-stall sampler, bake paused under a touch, frame-change hold (no mixed old/new frame, 8 → 0). Fast tiers 5,698 (5,694+4) Debug and Release, 0 failed. Release `e88cba87` installed on the iPad; owner check pending.

Session 54 — 2026-11-28: S4 memory manager merged (one eviction order by NextUse/ComesBack, undo steps as budget entries, R1 reserve of one picture; fast tiers 5,795 (5,791+4) Debug and Release; playcheck GREEN, app peak 1,015 MiB). Xcode sign-out root-caused as an account removed days before expiry and hidden by the cached profile; resigner now checks the account every tick and no longer sets a keychain auto-lock. iPad build expired, awaiting owner sign-in.

Session 55 — 2026-11-29: pan jitter fixed (right-angle snap decided per gesture, `CanvasViewNavigation`), released `b06ac9e7`; memory popups fixed (only R1 refusals notify; undo 5 in memory, rest spilled to disk; raster double charge removed), fast tiers 5,805 Debug + Release, playcheck GREEN. S5 held: a logic test hung (deadlock suspected), BlendModes near-tie red. Fill bleed / Owner's V fixed (`a56856d3`, Mend Gaps leaves other fills alone). Owner reported Move resize vanishing, Recolour, and called the memory manager broken; sweep approved.

Session 56 — 2026-12-04: TODO 21b merged — recordings carry every frame's bake bar, the lasso/Move selection, per-cel element counts and the undo stack; snapshot main share 0.10 ms flat (work off main); flight saves now carry the scene. Fast tier 5,886 (5,882+4) Debug, 0 failed. TODO 18 worker running on tmp/dec3-s18.

Session 57 — 2026-12-04: 20 of main's 35 red UI tests fixed (`00cdcae0`): the Select panel's rule switches stack so the membership picker reads whole in landscape, and the colour wheels stay in one row upright; 18 were iPad 9 test premises (tap-away now uses the side rail). Fast tier Release 5,886, 0 failed. TODO 18 squashed onto main for its re-check; its A/B moved to the iPad (two pairs).
