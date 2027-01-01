#!/usr/bin/env bash
# Runs the tests of the API in four parts side by side. They mostly wait: for each other, as
# sqlx gives all tests of one process 20 database connections together, and for time to pass.
#
# Cargo starts every test program through it when told to, so no program can be forgotten:
#   CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUNNER=$PWD/tests/in_parts.sh cargo test --locked
# PostgreSQL then needs room for about 100 connections. Its usual limit is just below that.
set -euo pipefail

parts=4
program=$1
shift

# Anything else, such as a run of chosen tests, goes as it always does.
if [[ $(basename "$program") != api-* || $# -gt 0 ]]; then
  exec "$program" "$@"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$program" --list --format terse > "$work/list"
sed -n 's/: test$//p' "$work/list" > "$work/all"

running=()
for part in $(seq "$parts"); do
  # Every fourth test, so that the slow ones of one file are spread out.
  mapfile -t tests < <(awk -v n="$parts" -v part="$part" 'NR % n == part - 1' "$work/all")
  "$program" --exact --test-threads 4 "${tests[@]}" 2>&1 \
    | tee "$work/$part" | sed -u "s/^/[$part] /" &
  running+=($!)
done

failed=0
for one in "${running[@]}"; do
  wait "$one" || failed=1
done

# A test that ended up in no part must not go unnoticed.
sed -nE 's/ - should panic \.\.\./ .../; s/^test (.+) \.\.\. (ok|FAILED|ignored.*)$/\1/p' "$work"/[1-9]* | sort > "$work/ran"
if ! [ -s "$work/all" ] || ! diff <(sort "$work/all") "$work/ran"; then
  echo "The parts did not run every test of the list once."
  failed=1
fi
echo "Ran $(wc -l < "$work/ran") of $(wc -l < "$work/all") tests in $parts parts."
grep -h '^test .* FAILED$' "$work"/[1-9]* || true
exit "$failed"
