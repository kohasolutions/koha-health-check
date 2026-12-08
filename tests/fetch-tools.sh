#!/usr/bin/env bash
# Downloads the pinned test tools into tests/.cache (not committed): bats, and jq for reading the JSON report. The checksum is pinned, so a changed download
# fails loudly instead of running unknown code.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .cache && cd .cache
fetch() { # url sha256 file
  [ -f "$3" ] && echo "$2  $3" | sha256sum -c --status && return 0
  curl -fsSL -o "$3" "$1"
  echo "$2  $3" | sha256sum -c - >/dev/null || { echo "checksum mismatch for $1" >&2; rm -f "$3"; exit 1; }
}
fetch https://github.com/bats-core/bats-core/archive/refs/tags/v1.11.1.tar.gz 5c57ed9616b78f7fd8c553b9bae3c7c9870119edd727ec17dbd1185c599f79d9 bats.tar.gz
fetch https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-amd64 5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5 jq-linux-amd64
[ -x bats-core-1.11.1/bin/bats ] || tar -xzf bats.tar.gz
mkdir -p bin && install -m 755 jq-linux-amd64 bin/jq
echo "tools ready in tests/.cache"
