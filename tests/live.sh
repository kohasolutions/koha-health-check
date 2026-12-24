#!/usr/bin/env bash
# Live test: the released single file against a real Koha server. Writes TESTED.md, the report in README.md
# and test-run.txt (the log attached to each release). Needs Docker, about 6 GB of disk and 8 GB of memory.
#
#   bash tests/live.sh                      Koha 26.11 on Debian 13, with Zebra and then Elasticsearch
#   SUITE=26.05 BASE=ubuntu:24.04 bash tests/live.sh     another Koha release or system
#   ES_IMAGE= bash tests/live.sh            without Elasticsearch
#
# It builds a server of its own (tests/live/Dockerfile: systemd, MariaDB, Koha from Koha's package repository) and
# starts it three times, so that three parts of the test run at once. Each gets an instance with 25 records, has one
# thing at a time broken (tests/live/scenarios.sh), and is removed at the end. No Koha that is already on this machine is touched.
set -Eeuo pipefail
cd "$(dirname "$0")/.."

SUITE=${SUITE:-26.11}
BASE=${BASE:-debian:trixie}
ES_IMAGE=${ES_IMAGE-koha/elasticsearch-icu:8.x}
ES_PASSWORD=live-test-only
IMAGE=khc-live:$SUITE-${BASE//[:\/]/-}
NAME=khc-live-$$
LOG=test-run.txt

cleanup() {
  docker rm -f "$NAME-1" "$NAME-2" "$NAME-3" "$NAME-es" >/dev/null 2>&1 || true
  docker network rm "$NAME" >/dev/null 2>&1 || true
}
[ -n "${KEEP:-}" ] || trap cleanup EXIT # KEEP=1 leaves the servers, to look at a failure
box() { docker exec "$NAME-$1" bash -c "$2"; }

bash tools/build.sh
docker build -q --build-arg "SUITE=$SUITE" --build-arg "BASE=$BASE" -t "$IMAGE" tests/live >/dev/null
docker network create "$NAME" >/dev/null
if [ -n "$ES_IMAGE" ]; then
  docker run -d --name "$NAME-es" --network "$NAME" --network-alias elastic --memory 1500m \
    -e discovery.type=single-node -e "ES_JAVA_OPTS=-Xms512m -Xmx512m" -e xpack.security.enabled=true \
    -e xpack.security.http.ssl.enabled=false -e "ELASTIC_PASSWORD=$ES_PASSWORD" \
    -e cluster.routing.allocation.disk.threshold_enabled=false "$ES_IMAGE" >/dev/null
fi

start_server() { # part: a server with Koha set up and the tool in /root
  local name=$NAME-$1 state='' log=/tmp/khc-live-setup-$1.log
  # Not --privileged: SYS_ADMIN is what systemd needs to mount its own things inside the container.
  docker run -d -t --name "$name" --hostname koha-server --network "$NAME" --cgroupns=private --tmpfs /run \
    --tmpfs /run/lock --cap-add SYS_ADMIN --security-opt apparmor=unconfined --memory 3g \
    -v "$PWD:/khc:ro" "$IMAGE" >/dev/null
  for _ in $(seq 60); do
    state=$(docker exec "$name" systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
  done
  box "$1" 'bash /khc/tests/live/setup.sh' >"$log" 2>&1 ||
    { tail -n 30 "$log"; echo "The setup of server $1 failed: $log"; return 1; }
  docker cp -q dist/koha-health-check.sh "$name:/root/koha-health-check.sh"
}
echo "Setting up three servers with Koha $SUITE…"
starts=()
for part in 1 2 3; do start_server "$part" & starts+=($!); done
for pid in "${starts[@]}"; do wait "$pid" || exit 2; done
if [ -n "$ES_IMAGE" ]; then
  for _ in $(seq 60); do
    box 3 "curl -sf -u elastic:$ES_PASSWORD http://elastic:9200 >/dev/null" && break
    sleep 2
  done
  ES_VERSION=$(box 3 "curl -s -u elastic:$ES_PASSWORD http://elastic:9200 | jq -r .version.number")
fi

VERSION=$(sed -n 's/^KHC_VERSION=//p' koha-health-check.sh)
KOHA=$(box 1 "dpkg-query -W -f '\${Version}' koha-common")
DB=$(box 1 "mariadb -N -e 'SELECT VERSION()'")
OS=$(box 1 "sed -n 's/^PRETTY_NAME=//p' /etc/os-release | tr -d '\"'")
STARTED=$(date -u +%Y-%m-%dT%H:%M:%SZ)
WORK=$(mktemp -d)
runs=()
for part in 1 2 3; do
  # Judged by its output, not by its exit code.
  docker exec -e LANG=C.UTF-8 -e "PART=$part" -e "ES_PASSWORD=${ES_IMAGE:+$ES_PASSWORD}" "$NAME-$part" \
    bash /khc/tests/live/scenarios.sh >"$WORK/$part" 2>&1 &
  runs+=($!)
done
wait "${runs[@]}" || true
{
  echo "koha-health-check $VERSION"
  echo "file       dist/koha-health-check.sh sha256 $(sha256sum dist/koha-health-check.sh | cut -c1-64)"
  echo "Koha       $KOHA (package koha-common)"
  echo "system     $OS, systemd, $DB${ES_IMAGE:+, Elasticsearch $ES_VERSION}"
  echo "started    $STARTED, on three equal servers at the same time"
  cat "$WORK"/[123]
  passed=$(cat "$WORK"/[123] | grep -c '^PASS' || true)
  failed=$(cat "$WORK"/[123] | grep -c '^FAIL' || true)
  # A part that stopped half way has no totals line, and that is a failure too.
  for part in 1 2 3; do
    tail -n 1 "$WORK/$part" | grep -Eq '^[0-9]+ passed, [0-9]+ failed$' || { echo "FAIL  server $part did not finish"; failed=$((failed + 1)); }
  done
  printf '\n== All three servers\n%d passed, %d failed\n' "$passed" "$failed"
} >"$LOG"
rm -rf "$WORK"
cat "$LOG"
result=$(tail -n 1 "$LOG")
[[ $result == *" 0 failed" ]] || { echo "Live test failed; TESTED.md is unchanged."; exit 1; }

{
  cat <<END
# Tested

<!-- Written by \`bash tests/live.sh\`. Do not edit by hand. -->

The released file ran on a real Koha server, installed from Koha's own packages with one instance and 25 records.
Each problem below was caused on purpose. The tool had to report it, and had to pass again after the repair. "Its own
fix" means that the repair was the command the tool prints.

| | |
|---|---|
| koha-health-check | $VERSION |
| Koha | **${KOHA%%-*}** (package $KOHA) |
| Operating system | $OS, with systemd |
| Database | $DB |
| Search | Zebra${ES_IMAGE:+ and Elasticsearch $ES_VERSION} |
| Run at | $STARTED |
| Result | **${result%%,*}, 0 failed** |

| What was checked | Finding | Passed again after |
|---|---|---|
END
  # shellcheck disable=SC2016  # the backquotes are Markdown
  sed -nE 's/^PASS  (.*) \(([a-z_0-9.]+): (warn|fail), then ok after (.*)\)$/| \1 | `\2` \3 | \4 |/p' "$LOG" | sed 's/ warn |/ ⚠ |/; s/ fail |/ ✗ |/'
  echo
  echo "Also checked:"
  echo
  sed -nE '/, then ok after /d; s/^PASS  (.*)$/- \1/p' "$LOG"
  cat <<'END'

Not covered by this run, only by the unit tests: low memory and processes killed by Linux, an old or a development
version of Koha, recent 502 errors, "MySQL server has gone away", and a server that starts its services without
systemd.

The full log of this run is attached to the release as `test-run-v<version>.txt`.
END
} >TESTED.md
# The README shows the report of this run, never one typed by hand.
awk -v log_file="$LOG" '
  /<!-- report:start -->/ { print; print "```text"
    while ((getline line < log_file) > 0) { if (line == "--- end of report") on = 0; if (on) print line; if (line == "--- report") on = 1 }
    print "```"; skip = 1 }
  /<!-- report:end -->/ { skip = 0 }
  !skip' README.md >README.new
cat README.new >README.md && rm README.new
echo "TESTED.md written, and the report in README.md"
