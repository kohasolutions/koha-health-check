#!/usr/bin/env bash
# Builds the released tool: koha-health-check.sh with every file of checks/ inside it, so that a server needs one file.
#   bash tools/build.sh        writes dist/koha-health-check.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
awk '
  /# build:checks/ { skip = 1
    while (("ls checks/*.sh" | getline file) > 0) {
      print "# ── " file " " substr("──────────────────────────────────────────", 1, 60)
      while ((getline line < file) > 0) if (line !~ /^# shellcheck shell=/) print line
    }
    next }
  /# build:end/ { skip = 0; next }
  !skip' koha-health-check.sh >dist/koha-health-check.sh
bash -n dist/koha-health-check.sh
echo "dist/koha-health-check.sh: $(wc -l <dist/koha-health-check.sh) lines"
