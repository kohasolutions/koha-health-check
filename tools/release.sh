#!/usr/bin/env bash
# Publishes a release: refuses unless the live test of this exact file passed, then tags it and attaches the single
# file and the run log (test-run-v<version>.txt, the proof kohasolutions.com links to).
#   bash tools/release.sh 1.0.0            check everything, then publish
#   bash tools/release.sh 1.0.0 --check    only say whether it could be published
set -euo pipefail
cd "$(dirname "$0")/.."
V=${1:?usage: tools/release.sh <version> [--check]}
TAG="v$V"
stop() { echo "Not released: $*"; exit 1; }
[ -z "$(git status --porcelain)" ] || stop "commit everything first."
grep -q "^KHC_VERSION=$V\$" koha-health-check.sh || stop "koha-health-check.sh says a different version."
grep -q "^## \[$V\]" CHANGELOG.md || stop "CHANGELOG.md has no '## [$V]' entry."
bash tools/build.sh
[ -f test-run.txt ] || stop "no test-run.txt: run make test-live."
[[ $(tail -n 1 test-run.txt) == *" 0 failed" ]] || stop "test-run.txt does not show a passing run."
# The log names the file it tested, so a change after the test cannot slip through.
grep -q "sha256 $(sha256sum dist/koha-health-check.sh | cut -c1-64)\$" test-run.txt || stop "the tool changed after the live test: run make test-live again."
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || stop "push main first."
[ "$(gh run list -c "$(git rev-parse HEAD)" -L 1 --json conclusion --jq '.[0].conclusion')" = success ] || stop "CI has not passed on this commit."
[ "${2:-}" != --check ] || { echo "Ready to release $TAG"; exit 0; }
cp test-run.txt "dist/test-run-$TAG.txt"
notes=$(awk -v v="## [$V]" 'index($0, v) == 1 { on = 1; next } /^## / && on { exit } on' CHANGELOG.md)
git tag -a "$TAG" -m "koha-health-check $V"
git push origin "$TAG"
gh release create "$TAG" dist/koha-health-check.sh "dist/test-run-$TAG.txt" --title "koha-health-check $V" --notes "$notes"
echo "Released $TAG"
