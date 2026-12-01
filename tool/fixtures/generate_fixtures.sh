#!/bin/sh
# Regenerates test/fixtures/ from the released code. Run from the package root.
set -e
ROOT=$(pwd)
WT=$(mktemp -d)/esp-1.0.1
git worktree add -q "$WT" 61d8088
trap 'git worktree remove --force "$WT"' EXIT
mkdir -p "$WT/test/fixture_capture"
cp tool/fixtures/capture_1_0_1_test.dart "$WT/test/fixture_capture/"
(cd "$WT" && flutter pub get >/dev/null && \
  FIXTURE_OUT="$ROOT/test/fixtures/legacy_1_0_1.json" flutter test test/fixture_capture)
dart run tool/fixtures/generate_pre_1_0.dart
echo "fixtures written to test/fixtures/"
