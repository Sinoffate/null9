#!/usr/bin/env bash
# Runs one half of the app's tests: scripts/test_app_part.sh 1, or 2 for the other half.
#
# "App builds" gives each half a machine of its own, because all of them take 20 minutes on one.
# Every second file goes to the other half, so a new file is in exactly one of them by itself.
set -euo pipefail

part=${1:-}
[[ $part == [12] ]] || { echo "Say which half: 1 or 2." >&2; exit 2; }
cd "$(dirname "$0")/../app"

find test -name '*_test.dart' | LC_ALL=C sort > "${TMPDIR:-/tmp}/app-tests"
mapfile -t files < <(awk -v part="$part" 'NR % 2 == part % 2' "${TMPDIR:-/tmp}/app-tests")
# Without a name, Flutter would run all of them.
(( ${#files[@]} > 0 )) || { echo "There are no tests." >&2; exit 1; }
echo "Half $part has ${#files[@]} of $(wc -l < "${TMPDIR:-/tmp}/app-tests") files."
# By itself, Flutter uses only half of the cores.
flutter test --concurrency="$(nproc)" "${files[@]}"
