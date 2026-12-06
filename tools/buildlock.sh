#!/bin/bash
# tools/buildlock.sh — run a build holding one of BUILDLOCK_SLOTS (default 2) build slots.
#
# **Why (Dec 6).** With test runs gated per class, nine Release builds compiled at once on this 8-core Mac:
# 5 % CPU idle, 13 GiB swapped, every build crawling. Builds take turns here, tests take turns in simlock.sh's
# two slots. Hold this lock for the compile only (`xcodebuild build-for-testing`), never across a test run.
#
#   tools/buildlock.sh xcodebuild build-for-testing -project ... -destination ...
#
# The slot logic is simlock.sh's, pointed at its own lock directory.
SLOTS="${BUILDLOCK_SLOTS:-2}"
exec env SIMLOCK_ROOT=/tmp/paintapp-buildlock SIMLOCK_SLOTS="$SLOTS" "$(dirname "$0")/simlock.sh" "$@"
