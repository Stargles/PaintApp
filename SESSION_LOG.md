# Session Log



Session 55 — 2026-11-29: pan jitter fixed (right-angle snap decided per gesture, `CanvasViewNavigation`), released `b06ac9e7`; memory popups fixed (only R1 refusals notify; undo 5 in memory, rest spilled to disk; raster double charge removed), fast tiers 5,805 Debug + Release, playcheck GREEN. S5 held: a logic test hung (deadlock suspected), BlendModes near-tie red. Fill bleed / Owner's V fixed (`a56856d3`, Mend Gaps leaves other fills alone). Owner reported Move resize vanishing, Recolour, and called the memory manager broken; sweep approved.

Session 56 — 2026-12-04: TODO 21b merged — recordings carry every frame's bake bar, the lasso/Move selection, per-cel element counts and the undo stack; snapshot main share 0.10 ms flat (work off main); flight saves now carry the scene. Fast tier 5,886 (5,882+4) Debug, 0 failed. TODO 18 worker running on tmp/dec3-s18.

Session 57 — 2026-12-04: 20 of main's 35 red UI tests fixed (`00cdcae0`): the Select panel's rule switches stack so the membership picker reads whole in landscape, and the colour wheels stay in one row upright; 18 were iPad 9 test premises (tap-away now uses the side rail). Fast tier Release 5,886, 0 failed. TODO 18 merged (`d540267e`, squash of 108 commits): fast tier 5,897+4 Release, playcheck GREEN; not staged — iPad A/B (two pairs, fixture app) better on peaks and notices (play 1116 → 0) but worse on steady play/scrub memory (+123–176 MiB), plain bake (+13 %) and refusals in three modes. Dec 5: TODO 18 staging fix (`a98c7afe`) — iPad A/B passes (plain bake 2.19 → 1.66 s/frame, steady play 802 → 362 MiB, notices 0); 13 more red UI tests fixed (`395d4f64`); TODO 40 steps 1–2 merged (`fc2a3e45`).
Session 58 — 2026-12-05: TODO 40 steps 3–5 merged (new evaluator, arm bends, groups/guides/lattice removed); Liquify L1 merged, L2–L3 core on tmp/dec5-liq2; landing fix on tmp/dec5-landing held (main-thread cost).
Session 59 — 2026-12-07: merged F2–F4b (film and sound), 3D E4/H2, Liquify L4–L7, TODO 190 (live pair at rest, one pair per edit), buildlock split; 192 and 3D A1 in repair.
