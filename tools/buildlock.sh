#!/bin/bash
# tools/buildlock.sh — run a build holding a build slot. Two kinds, one slot each by default:
#   Release builds (timing and bench runs, the orchestrator's batch) share BUILDLOCK_RELEASE_SLOTS (default 1);
#   every other build (a worker's Debug gate) shares BUILDLOCK_SLOTS (default 1).
# **Why (Dec 6).** Nine Release builds at once on this 8-core, 16 GiB Mac: 5 % CPU idle, 13 GiB swapped, every build
# crawling. **Why two kinds (Dec 7).** With one shared pool, a worker's incremental Debug build (minutes; it unblocks a
# merge) waited 46 min behind four Release timing builds (20–30 min each). A Debug build never queues behind Release.
# Hold this lock for the compile only (`xcodebuild build-for-testing`), never across a test run.
#   tools/buildlock.sh xcodebuild build-for-testing -project ... -configuration Debug -destination ...
# The slot logic is simlock.sh's, pointed at its own lock directories.
case " $* " in
  *" -configuration Release "*) ROOT=/tmp/paintapp-buildlock;       SLOTS="${BUILDLOCK_RELEASE_SLOTS:-1}" ;;
  *)                            ROOT=/tmp/paintapp-buildlock-debug; SLOTS="${BUILDLOCK_SLOTS:-1}" ;;
esac
exec env SIMLOCK_ROOT="$ROOT" SIMLOCK_SLOTS="$SLOTS" "$(dirname "$0")/simlock.sh" "$@"
