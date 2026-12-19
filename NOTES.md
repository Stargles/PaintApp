# TODO 40, Dec 19, arm and continuity

1. Scope. Resolve only reproduced gaps in matched vector strokes. Keep the opening between two separate marks, whole texture, opacity and speed. Root owns lane, TODO/HANDOFF and merge. No full gates or device runs here.
2. State. Base 05f9fe09 (fingers and saved correction). Tests through 7c9a8c28. Candidate uses a single pen path for compatible whole matches and corrects endpoint losses during partial matching. Unverified. Do not merge yet.
3. Evidence. ~/PaintWork/dec19-continuity/original.log, red.out. Red at 50% for the elbow, no tip for 9 of 101 poses, wrist 27.92 vs 8.78 and 6.78. Two strokes painted at 0.35 produce 0.5775 at 45% on a short reverse trace. Trial plot arm-1024.png approved by root for further proof, not final.
4. Decisions. Protect actual pen endpoints at junctions and stationary ends. Trial first/second moves the gap to the shoulder, third/fourth preserves it there but changes the sketch cube. Restrict to 1:1 pen strokes. The second original includes an elbow loop. Check its onset for a pop. Different pen settings, sketches and registration-based owner faces keep original texture. Display after corrections avoids losing a warp.
5. Open. Need candidate geometry, speed, Debug red/green/mutations, UI actual A/B. Printed test selectors from sources. Leave original if no clear improvement.
6. Commands. ~/PaintWork/dec19-continuity/perf.sh bench (swiftc probe), run.sh check, ui.sh red <Class/test> for simulator on lane grant. Evidence stays in that folder. No background commands. Temporary mutation from committed candidate first, restore same bytes.
7. Next. Wait for root granting standalone or full single native lane. Disk 77 GiB. Read AGENTS, CLAUDE, docs/TESTING. No usage tool available.
