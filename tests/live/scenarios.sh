#!/usr/bin/env bash
# Inside the test server (tests/live.sh starts it): breaks one real thing at a time and checks the tool's finding.
#
#   scenario TITLE ID STATUS BREAK [REPAIR]
#     BREAK   commands that cause the problem, as it happens on a real server
#     REPAIR  commands that end it. Left out wherever the tool prints a fix a machine can run: then the tool's OWN
#             fix text is run, so the test also proves that the advice works.
#
# Every scenario must give the finding after BREAK, and "ok" after the repair. Prints PASS/FAIL lines for the log.
# shellcheck disable=SC2015  # A && pass || fail: pass always succeeds, so fail runs only when A is false
set -uo pipefail
INST=library
CONF=/etc/koha/sites/$INST/koha-conf.xml
PART=${PART:?1, 2 or 3} # tests/live.sh runs the parts at the same time, each on a server of its own
TOOL=/root/koha-health-check.sh # the single released file, not the source tree
REPORT=/tmp/report.json
ES_PASSWORD=${ES_PASSWORD:-}
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$*"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$*"; }
section() { printf '\n== %s\n' "$*"; }
sql() { koha-mysql "$INST" -N -B -e "$1"; }
report() { bash "$TOOL" --json >"$REPORT"; }
field() { jq -r --arg id "$1" --arg f "$2" '[.results[] | select(.id == $id) | .[$f]] | join("\n")' "$REPORT"; }
# systemd refuses a 4th start of a unit within a minute; a person is slower than this test.
quiet() { systemctl reset-failed 2>/dev/null; bash -c "$1" >/tmp/out 2>&1 </dev/null; }
# Some findings have no "ok" of their own: when the problem ends, the line is gone.
gone_is_ok() { [[ " plack.enabled plack.proxy plack.recent_502 db.gone_away " == *" $1 "* ]]; }
# A service may need a moment after its command returns: ask until the wanted answer, for at most 20 seconds.
until_status() { # id status
  local tries=10
  while ((tries-- > 0)); do
    report
    [ "$(field "$1" status)" = "$2" ] && return 0
    [ "$2" = ok ] && gone_is_ok "$1" && [ -z "$(field "$1" status)" ] && [ "$(field db.connect status)" = ok ] && return 0
    sleep 2
  done
  return 1
}

scenario() {
  local title=$1 id=$2 want=$3 break=$4 repair=${5:-} by='its own fix'
  quiet "$break"
  if ! until_status "$id" "$want"; then
    fail "$title: $id should be $want, is '$(field "$id" status)' ($(tail -n 1 /tmp/out))"
  else
    printf '      %s\n' "$(field "$id" title | head -n 1)"
  fi
  if [ -z "$repair" ]; then repair=$(field "$id" fix); else by='repair'; fi
  quiet "$repair"
  if until_status "$id" ok; then
    pass "$title ($id: $want, then ok after $by)"
  else
    fail "$title: $id still '$(field "$id" status)' after $by ($(tail -n 2 /tmp/out | tr '\n' ' '))"
  fi
}

# What the tool must never change: Koha's settings and files, the data, and which services run.
fingerprint() {
  { find /etc /var/lib/koha /var/spool/koha /var/spool/cron -xdev -type f -printf '%p %m %u %s %T@\n' 2>/dev/null
    find /etc/koha /etc/apache2 /etc/cron.d /etc/cron.daily /etc/cron.hourly -type f -exec sha256sum {} +
    # Without sessions: the tool opens the OPAC and the staff page once, and Koha notes each visitor there.
    mariadb-dump --skip-dump-date --skip-comments --single-transaction --ignore-table="koha_$INST.sessions" "koha_$INST"
    systemctl list-units --all --plain --no-legend 'koha-*' apache2.service mariadb.service cron.service exim4.service |
      awk '{ print $1, $3 }'; } | sort | sha256sum
}

if [ "$PART" = 1 ]; then
section "A healthy server"
report; code=$?
# The disk is the one of the machine that runs this test, so the finding is compared with df instead.
used=$(df -P / | awk 'NR == 2 { sub(/%/, "", $5); print $5 }')
want=ok; [ "$used" -ge 90 ] && want=warn; [ "$used" -ge 97 ] && want=fail
[ "$(field system.disk status)" = "$want" ] && pass "system.disk is $want: this machine's disk is $used % used" || fail "system.disk"
bad=$(jq -r '.results[] | select(.status != "ok" and .id != "system.disk") | "\(.id): \(.title) \(.detail)"' "$REPORT")
case $want in ok) exit_code=0 ;; warn) exit_code=1 ;; *) exit_code=2 ;; esac
if [ $code = $exit_code ] && [ -z "$bad" ]; then pass "every other check passes, exit code $code"; else fail "exit $code, not healthy: $bad"; fi
bash "$TOOL"

section "Read-only"
before=$(fingerprint)
bash "$TOOL" >/dev/null; bash "$TOOL" --json >/dev/null
[ "$before" = "$(fingerprint)" ] && pass "two runs changed no setting, no file of Koha, no row of the database (but for the visitor sessions of the two pages it opens) and no service" || fail "a run changed something"
[ "$(bash <"$TOOL" | head -c 17)" = koha-health-check ] && pass "the file also runs from a pipe" || fail "does not run from a pipe"

section "Web and Plack"
scenario "Apache stopped" apache.running fail "systemctl stop apache2"
scenario "Apache module rewrite off" apache.modules fail "a2dismod -f rewrite; systemctl restart apache2"
scenario "Plack stopped" plack.running fail "koha-plack --stop $INST"
scenario "Plack switched off" plack.enabled warn "koha-plack --stop $INST; koha-plack --disable $INST; systemctl restart apache2"
scenario "module proxy_http off" plack.proxy fail "rm /etc/apache2/mods-enabled/proxy_http.load"

scenario "Plack hangs: connected, but no page" web.opac fail "pkill -STOP -u $INST-koha -f starman" "pkill -CONT -u $INST-koha -f starman"

section "Instance and versions"
scenario "instance disabled" instance.enabled warn "koha-disable $INST; systemctl reload apache2"
scenario "koha-conf.xml missing" instance.config fail "mv $CONF /root/conf.keep" "mv /root/conf.keep $CONF"
scenario "koha-conf.xml damaged" instance.config fail "cp -p $CONF /root/conf.keep; sed -i 's#</config>##' $CONF" "mv /root/conf.keep $CONF"
scenario "Debian 11, whose updates have ended" system.os fail \
  "cp -pP /etc/os-release /root/os.keep; rm /etc/os-release; printf 'PRETTY_NAME=\"Debian GNU/Linux 11 (bullseye)\"\nID=debian\nVERSION_ID=\"11\"\n' >/etc/os-release" \
  "rm /etc/os-release; cp -pP /root/os.keep /etc/os-release"

section "Database"
scenario "database stopped" db.connect fail "systemctl stop mariadb"
# Koha's passwords hold characters a shell would read, so the user's own definition is kept and put back.
mariadb -N -e "SHOW CREATE USER 'koha_$INST'@'localhost'" | sed 's/^CREATE/ALTER/' >/root/user.sql
scenario "wrong database password" db.connect fail "mariadb -e \"ALTER USER 'koha_$INST'@'localhost' IDENTIFIED BY 'other'\"" \
  "mariadb </root/user.sql"
VERSION_NOW=$(sql "SELECT value FROM systempreferences WHERE variable = 'Version'")
scenario "Koha upgraded, database not" db.version fail \
  "koha-mysql $INST -e \"UPDATE systempreferences SET value = '$(awk -v v="$VERSION_NOW" 'BEGIN { printf "%.7f", v - 0.0000001 }')' WHERE variable = 'Version'\""
scenario "database newer than Koha" db.version fail \
  "koha-mysql $INST -e \"UPDATE systempreferences SET value = '99.0000000' WHERE variable = 'Version'\"" \
  "koha-mysql $INST -e \"UPDATE systempreferences SET value = '$VERSION_NOW' WHERE variable = 'Version'\""

fi

if [ "$PART" = 2 ]; then
section "The report shown in the README: one worker stopped"
quiet "koha-worker --stop --queue long_tasks $INST"; until_status jobs.worker fail
echo "--- report"
bash "$TOOL"
echo "--- end of report"
quiet "$(field jobs.worker fix)"; until_status jobs.worker ok

section "Search with Zebra"
scenario "Zebra stopped" search.engine fail "koha-zebra --stop $INST"
scenario "index emptied" search.index fail \
  "koha-zebra --stop $INST; rm -rf /var/lib/koha/$INST/biblios/register/* /var/lib/koha/$INST/biblios/shadow/*; koha-zebra --start $INST"
scenario "indexer stopped" search.indexer fail "koha-indexer --stop $INST"
scenario "a saved record waits for the index" search.queue warn \
  "koha-indexer --stop $INST; koha-mysql $INST -e \"INSERT INTO zebraqueue (biblio_auth_number, operation, server, time) VALUES (1, 'specialUpdate', 'biblioserver', NOW() - INTERVAL 2 HOUR)\""

section "Background jobs"
scenario "one worker stopped" jobs.worker fail "koha-worker --stop --queue long_tasks $INST"
scenario "a job stuck at New" jobs.waiting warn \
  "koha-worker --all-queues --stop $INST; koha-mysql $INST -e \"INSERT INTO background_jobs (status, type, queue, data, context, enqueued_on) VALUES ('new', 'update_holds_queue_for_biblios', 'default', '{\\\"biblio_ids\\\":[1]}', '{}', NOW() - INTERVAL 2 HOUR)\""

section "Cron"
scenario "cron stopped" cron.running fail "systemctl stop cron"
scenario "schedule file deleted" cron.files fail "rm /etc/cron.d/koha-common"
scenario "daily script not executable" cron.files fail "chmod 644 /etc/cron.daily/koha-common"
scenario "no scheduled job has run" cron.recent warn \
  "koha-mysql $INST -e \"UPDATE systempreferences SET value = 1 WHERE variable = 'CronjobLog'\"; systemctl restart memcached; koha-plack --restart $INST" \
  "/etc/cron.hourly/koha-common"

section "Mail"
scenario "sending switched off" mail.enabled warn "koha-email-disable $INST"
scenario "mail server stopped" mail.server fail "systemctl stop exim4" "systemctl start exim4"
notice() { # address status queued-hours-ago
  printf '%s' "INSERT INTO message_queue (borrowernumber, subject, content, message_transport_type, status, time_queued, to_address, from_address, content_type) SELECT borrowernumber, 'Test', 'Test', 'email', '$2', NOW() - INTERVAL $3 HOUR, '$1', 'library@example.org', 'text/plain' FROM borrowers LIMIT 1"
}
scenario "a notice waits two hours" mail.pending warn "koha-mysql $INST -e \"$(notice root@localhost pending 2)\""
[ "$(sql "SELECT status FROM message_queue ORDER BY message_id DESC LIMIT 1")" = sent ] &&
  pass "that notice was then really sent by Koha" || fail "the notice is $(sql "SELECT status, failure_code FROM message_queue ORDER BY message_id DESC LIMIT 1")"
scenario "Koha fails to send a notice" mail.failed warn \
  "koha-mysql $INST -e \"$(notice 'not an address' pending 0)\"; koha-foreach --chdir --enabled --email /usr/share/koha/bin/cronjobs/process_message_queue.pl" \
  "koha-mysql $INST -e \"DELETE FROM message_queue WHERE status = 'failed'\""

fi

if [ "$PART" = 3 ]; then
section "Error pages and logs"
BREAK_TABLE="koha-mysql $INST -e 'RENAME TABLE branches TO branches_gone'; systemctl restart memcached; koha-plack --restart $INST; curl -s -H 'Host: $INST.example.org' http://localhost/cgi-bin/koha/opac-main.pl"
MEND_TABLE="koha-mysql $INST -e 'RENAME TABLE branches_gone TO branches'; systemctl restart memcached; koha-plack --restart $INST; for f in /var/log/koha/$INST/*.log; do : >\$f; done"
scenario "a table is gone: the OPAC shows an error page" web.opac fail "$BREAK_TABLE" "$MEND_TABLE"
scenario "the same, seen in the logs" logs.errors warn "$BREAK_TABLE" "$MEND_TABLE"

section "Backups"
scenario "no backup" backup.recent fail "rm /var/spool/koha/$INST/*"
scenario "backup three days old" backup.recent warn "touch -d '3 days ago' /var/spool/koha/$INST/*.sql.gz"

section "Disk"
SMALL="mkdir -p /var/spool/koha; mount -t tmpfs -o size=20m tmpfs /var/spool/koha/$INST"
report; disk_before=$(field system.disk status)
quiet "$SMALL; head -c 19500000 /dev/zero >/var/spool/koha/$INST/fill"
if mountpoint -q "/var/spool/koha/$INST"; then
  KHC_SPOOL=/var/spool/koha/$INST bash "$TOOL" --json >"$REPORT"
  [[ $(field system.disk detail) == *"/var/spool/koha/$INST: "*"of its space used"* ]] && pass "a disk at $(df -P "/var/spool/koha/$INST" | awk 'NR == 2 { print $5 }') is reported" || fail "full disk not reported: $(field system.disk detail)"
  quiet "umount /var/spool/koha/$INST"; report
  [ "$(field system.disk status)" = "$disk_before" ] && pass "and no longer once it is gone" || fail "disk finding stays"
else fail "could not mount the small disk"; fi

if [ -n "$ES_PASSWORD" ]; then
  section "Search with Elasticsearch"
  pref() { echo "koha-mysql $INST -e \"UPDATE systempreferences SET value = '$1' WHERE variable = 'SearchEngine'\"; systemctl restart memcached; koha-plack --restart $INST"; }
  sed -i "s#<server>[^<]*</server>\(.*cluster\)#<server>elastic:9200</server>\1#; s#<cxn_pool>Static#<userinfo>elastic:$ES_PASSWORD</userinfo><cxn_pool>Static#" "$CONF"
  quiet "$(pref Elasticsearch); koha-es-indexer --start $INST"
  scenario "no index yet" search.index fail "true"
  scenario "Elasticsearch indexer stopped" search.indexer fail "koha-es-indexer --stop $INST"
  scenario "wrong Elasticsearch password" search.engine fail "sed -i 's#<userinfo>elastic:#&x#' $CONF" "sed -i 's#<userinfo>elastic:x#<userinfo>elastic:#' $CONF"
  scenario "Elasticsearch unreachable" search.engine fail "sed -i 's#elastic:9200#elastic:9299#' $CONF" "sed -i 's#elastic:9299#elastic:9200#' $CONF"
  grep -q "$ES_PASSWORD" "$REPORT" && fail "the password is in the report" || pass "the password is not in the report"
  quiet "$(pref Zebra)"
fi

fi

section "After everything, server $PART"
# The tool looks back over a day of logs, so what was broken on purpose is still in them.
quiet "for f in /var/log/koha/$INST/*.log; do : >\$f; done"
# A service restarted a moment ago gets the same 20 seconds as in every scenario.
for _ in $(seq 10); do
  report
  bad=$(jq -r '.results[] | select(.status != "ok" and .id != "system.disk") | "\(.id): \(.title) \(.detail)"' "$REPORT")
  [ -z "$bad" ] && break
  sleep 2
done
[ -z "$bad" ] && pass "server $PART of 3 is healthy again after all of its repairs" || fail "left over: $bad"
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
