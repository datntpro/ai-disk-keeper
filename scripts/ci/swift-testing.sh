#!/bin/bash
# Runs the Swift Testing (`@Test`) suites and fails if they did not really run (#241).
# `swift test` on the CI toolchain (Swift 6.2) can exit 0 with zero Swift Testing tests, so
# the run is also checked for the "Test run with N tests" summary and a minimum total.
# Usage: scripts/ci/swift-testing.sh [extra swift test args]
set -euo pipefail
MIN_TESTS="${ADK_MIN_SWIFT_TESTING:-63}"
LOG="$(mktemp -t swift-testing.XXXXXX)"
swift test --disable-xctest "$@" 2>&1 | tee "$LOG"
total=$(grep -E "Test run with [0-9]+ test" "$LOG" | sed -E 's/.*Test run with ([0-9]+) test.*/\1/' | awk '{s+=$1} END {print s+0}')
echo "Swift Testing total: $total tests (minimum $MIN_TESTS)"
if [ "$total" -lt "$MIN_TESTS" ]; then
  echo "::error::Swift Testing ran $total tests, expected at least $MIN_TESTS"
  exit 1
fi
