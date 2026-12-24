#!/usr/bin/env bash
# Runs tests/unit.bats in several parts at once (each test has a server of its own, so they cannot disturb each
# other): bash tests/run.sh [PARTS]. Prints the failures and a total; fails if any test failed or did not run.
# One test, or in order: tests/.cache/bats-core-1.11.1/bin/bats -f 'name' tests/unit.bats
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PARTS=${1:-$(nproc)}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cp -r "$ROOT/." "$WORK/repo"
cd "$WORK/repo/tests" || exit 2
total=$(grep -c '^@test' unit.bats)
for ((k = 0; k < PARTS; k++)); do
  # Everything outside the tests (setup, helpers), and every PARTS-th test.
  awk -v k="$k" -v parts="$PARTS" '/^@test/ { inside = 1; mine = (n++ % parts == k) } !inside || mine; /^}$/ { inside = 0 }' \
    unit.bats >"part$k.bats"
  .cache/bats-core-1.11.1/bin/bats "part$k.bats" >"$WORK/out$k" 2>&1 &
done
wait
passed=$(cat "$WORK"/out* | grep -c '^ok ')
awk '/^not ok/ { show = 1 } /^ok / { show = 0 } show' "$WORK"/out*
echo "$passed of $total unit tests passed"
[ "$passed" = "$total" ]
