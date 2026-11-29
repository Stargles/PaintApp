# Handoff

## Start the next session — Claude Code

From `/Users/juliapark/Desktop/Kevin.P/PaintSoftware`, use this prompt:

> Resume PaintSoftware from HANDOFF.md. Read AGENTS.md, CLAUDE.md and the top of TODO.md; verify
> `main` equals `origin/main`; follow "Resume here".

## Resume here — November 28, 2026 (evening, Toronto)

1. **The iPad build is EXPIRED** (profile ran out Nov 28 03:31 UTC). Xcode on this Mac has no Apple ID account
   (removed ~Nov 21–24, hidden until expiry by the cached profile — TODO "Auto-resigner"). **Only the owner can fix
   it: Xcode → Settings → Accounts → sign in.** The resigner then signs `main` within ~5 min and installs when
   the iPad is available — confirm in `~/.config/paintapp/resign.log` (`VERDICT: OK`, then an install line).
   It now checks the account every tick and notifies him while a build still has days left.
2. **Merged on `main`:** scheduler S1, S2, S3a, S3b, **S4** (`61b511bb`: one eviction order, undo steps in the one
   budget, R1 reserve; fast tiers 5,795 Debug + Release, playcheck GREEN app peak 1,015 MiB — design §6 "S4 as
   built"), the resigner's account check (`4ade1561`). Not installed past `eb58e751` (S3b) until he signs in.
3. **Next, in order:** S5 (design §6: two merged pictures, always — also owns the Move lift's `renderIsolated` on
   main), S6 (bake throughput; S4's findings for it are in "S4 as built"), S7–S9, Liquify (TODO 11), Puppet Warp
   as a Move mode (TODO 12), triage of the pre-existing UI reds (TODO 7).
4. **Release** (once signed in, if the resigner has not already shipped `main`):
   `git worktree add ~/PaintWork/PaintApp-rel -b tmp/rel origin/main`, then `bash ~/PaintWork/rel.sh`.
5. **Owner checks pending:** frame steps, the open lasso, freezes, stroke flicker, Play on Test1; optionally untick
   "Lock after 60 minutes of inactivity" on the login keychain (our scripts had set it; no longer).

## How to work (owner rulings, 2026-11-27)

- Global rules in `~/.claude/CLAUDE.md` bind every session: pace against the 5-hour window only;
  a hook refuses to wake an agent over 200k tokens with a cold cache; subagents cache for 1 hour;
  worker hand-offs follow the seven-part NOTES.md checklist and are deleted once used.
- The orchestrator runs mechanical checks itself (fast tiers, playcheck, solo UI classes, reading
  result lines) — waiting costs it almost nothing — and sends workers only design work and failures.
  Brief workers to read narrowly: S4's first worker spent ~200k tokens reading before editing.
- The owner uses this Mac too: record CPU idle with every timing run and compare builds A/B
  interleaved; never assume quiet or busy.
- Every reply the owner sends costs usage: state scope and exclusions up front; ask only real decisions.
- Some old wait shells are frozen with SIGSTOP on purpose (ending them wakes finished agents); leave them.

TODO.md tracks outstanding work and owner rulings. Older checkpoints are in `git log -p HANDOFF.md`.
