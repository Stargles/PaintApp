# saves (Dec 23): hand-over notes, deleted before the branch merges
1. **Goal**: the two saved-project faults at the top of BUGS.md, red before and green after; one place decides ready / not
   available yet / needs a newer app / damaged. Done bar: the brief plus ~/PaintWork/dec23-sprint/WORKER.md.
2. **State**: branch tmp/dec23-saves. Commit 1 = tests and simulator hooks (red, old API); commit 2 = the fix, not yet built. Evidence ~/PaintWork/dec23-saves (build.sh, test.sh, udid = own simulator).
3. **Decisions**: a file whose own number is newer is not judged by its contents, only by being whole (its JSON parses, the
   files it names are there): the last format change (recipe 1 to 2) added a field the old decoder refused, so "same but for the number"
   would have repeated F1. Damage found anywhere else still makes the package damaged.
4. **Dead ends**: none yet.
5. **Open**: iCloud on a device is unmeasured.
6. **Gotchas**: ids.py must run in the worktree; the project title must match its file name or the launch pass renames it.
7. **Next**: `~/PaintWork/dec23-saves/build.sh green-build`, then test.sh over the two new classes and the storage classes, then mutate.
