#!/usr/bin/env bash
# `swift` with the right Xcode selected (see scripts/dev-env.sh). Usage: scripts/swift.sh test | build | run ...
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/dev-env.sh
case "${1:-}" in
  build|test|run) cmd="$1"; shift; exec swift "$cmd" --build-system swiftbuild "$@" ;;
  *) exec swift "$@" ;;
esac
