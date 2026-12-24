#!/usr/bin/env bats
# Unit tests: every check, every verdict, on a fixture server.
#
# Each test starts from a copy of tests/fixtures/server (a healthy Koha: Koha's own Apache template, Plack on, an
# up-to-date database) and breaks ONE thing, then asserts the finding, its fix and the article it links. The
# commands the checks call are replaced by tests/stubs (see tests/stubs/README.md). Run: make test-unit.
#
# Needs: bats-core and jq (tests/fetch-tools.sh fetches both), xmlstarlet (comes with Koha; apt elsewhere).

setup() {
  ROOT=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
  S=$BATS_TEST_TMPDIR/server
  cp -r "$ROOT/tests/fixtures/server" "$S"
  sed -i "s#KOHA_SRC#$S/koha-src#" "$S/sites/kohadev/koha-conf.xml"
  export KHC_SITES=$S/sites KHC_APACHE=$S/apache KHC_LOGS=$S/logs KHC_FUNCTIONS=$ROOT/tests/stubs/koha-functions.sh
  export KHC_VARLIB=$S/varlib KHC_ETC=$S/etc KHC_SPOOL=$S/spool KHC_BACKUPS=$S/backups
  export KHC_MEMINFO=$S/meminfo KHC_DISTRO_INFO=$S/distro-info
  backup "$S/spool/kohadev/kohadev-2026-12-24.sql.gz" '1 hour ago'
  export PATH="$ROOT/tests/stubs:$ROOT/tests/.cache/bin:$PATH" LANG=C.UTF-8
  unset "${!STUB_@}" NO_COLOR
}

# A backup file of a believable size, written at a given time: backup FILE WHEN
backup() { mkdir -p "$(dirname "$1")"; head -c 5000 /dev/zero >"$1"; touch -d "$2" "$1"; }
# Runs the tool with --json; $output is the report, $status the exit code.
hc() { run bash "$ROOT/koha-health-check.sh" --json "$@"; }
# The status / a field of one finding: st plack.running · field plack.running fix
st() { jq -r --arg id "$1" '[.results[] | select(.id == $id) | .status] | join(",")' <<<"$output"; }
field() { jq -r --arg id "$1" --arg f "$2" '[.results[] | select(.id == $id) | .[$f]] | join("|")' <<<"$output"; }
site() { echo "$S/apache/sites-available/kohadev.conf"; }

# ── A healthy server ─────────────────────────────────────────────────────────────────────────────────────────────

@test "healthy server: every check passes and the exit code is 0" {
  hc
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.results[].status] | unique | join(",")' <<<"$output")" = ok ]
  for id in koha.instances instance.config instance.enabled apache.running apache.modules web.opac web.staff \
    plack.running db.connect db.version search.engine search.index search.indexer search.queue jobs.worker \
    jobs.waiting cron.running cron.files cron.recent mail.enabled mail.server mail.pending mail.failed \
    system.disk system.memory system.os koha.version logs.errors backup.recent; do
    [ "$(st $id)" = ok ] || { echo "missing or not ok: $id"; return 1; }
  done
}

@test "json: one valid object whose summary counts its results" {
  hc
  jq -e '.tool == "koha-health-check" and (.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' <<<"$output"
  jq -e '.summary.ok == ([.results[] | select(.status == "ok")] | length)' <<<"$output"
  jq -e '.checked_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")' <<<"$output"
}

@test "text: one line per finding with ✓, grouped by server and instance, and a summary" {
  run bash "$ROOT/koha-health-check.sh"
  [ "$status" -eq 0 ]
  [[ $output == *$'\nServer\n'* ]]
  [[ $output == *$'\nInstance kohadev\n'* ]]
  [[ $output == *"✓ Plack is on and running"* ]]
  [[ $output == *"0 warnings, 0 failures"* ]]
}

@test "text --ascii: OK/WARN/FAIL instead of symbols, and the fix and article under a failure" {
  STUB_PLACK=down run bash "$ROOT/koha-health-check.sh" --ascii
  [ "$status" -eq 2 ]
  [[ $output == *"FAIL Plack is on in Apache but not running"* ]]
  [[ $output == *"Fix:  sudo koha-plack --start kohadev"* ]]
  [[ $output == *"Read: https://kohasolutions.com/knowledge-base/koha-plack-502-error"* ]]
  [[ $output != *"✗"* ]]
}

@test "the tool changes nothing: the server tree is identical before and after a run" {
  before=$(cd "$S" && find . -type f -exec sha256sum {} + | sort; find "$S" -printf '%p %m %s\n' | sort)
  hc
  STUB_DB=denied STUB_PLACK=down STUB_HTTP=500 hc
  STUB_ZEBRA=down STUB_INDEXER=down STUB_WORKER_DOWN=default STUB_CRON=down STUB_SMTP=7 STUB_PENDING=$'3\t2026-12-01' hc
  STUB_ENGINE=Elasticsearch STUB_ES=000 STUB_ES_INDEXER=down STUB_DISK=99 STUB_KERNEL='Out of memory: Killed process 1' hc
  after=$(cd "$S" && find . -type f -exec sha256sum {} + | sort; find "$S" -printf '%p %m %s\n' | sort)
  [ "$before" = "$after" ]
}

# ── Command line ─────────────────────────────────────────────────────────────────────────────────────────────────

@test "an unknown option exits 3 with the usage" {
  run bash "$ROOT/koha-health-check.sh" --nope
  [ "$status" -eq 3 ]
  [[ $output == *"unknown option --nope"* ]]
}

@test "--version prints the version" {
  run bash "$ROOT/koha-health-check.sh" --version
  [ "$status" -eq 0 ]
  [[ $output =~ ^koha-health-check\ [0-9]+\.[0-9]+\.[0-9]+$ ]]
}

@test "a named instance that does not exist is a failure, not an empty report" {
  hc nosuchlib
  [ "$status" -eq 2 ]
  [ "$(st instance.exists)" = fail ]
  [ "$(field instance.exists scope)" = nosuchlib ]
}

@test "not root: a warning says some checks may be wrong" {
  STUB_UID=1000 hc
  [ "$(st server.root)" = warn ]
  [[ $(field server.root detail) == *librarian* ]]
}

@test "a hung command is cut off by the time limit instead of hanging the report" {
  STUB_DB=hang KHC_TIMEOUT=1 hc
  [ "$(st db.connect)" = fail ]
}

# ── Instances ────────────────────────────────────────────────────────────────────────────────────────────────────

@test "Koha not installed: one failure with the install command" {
  KHC_FUNCTIONS=/nonexistent hc
  [ "$(st koha.installed)" = fail ]
  [[ $(field koha.installed fix) == *"apt install koha-common"* ]]
}

@test "no instance: a failure that shows koha-create" {
  rm -r "$S/sites/kohadev"
  hc
  [ "$(st koha.instances)" = fail ]
  [[ $(field koha.instances fix) == *koha-create* ]]
}

@test "koha-conf.xml missing: a failure, and no later check runs for that instance" {
  rm "$S/sites/kohadev/koha-conf.xml"
  hc
  [ "$(st instance.config)" = fail ]
  [ "$(field instance.config kb)" = https://kohasolutions.com/knowledge-base/koha-conf-xml-not-found ]
  [ -z "$(st db.connect)" ]
  [ -z "$(st plack.running)" ]
}

@test "koha-conf.xml broken XML: a failure quoting the parser" {
  sed -i 's#</config>##' "$S/sites/kohadev/koha-conf.xml"
  hc
  [ "$(st instance.config)" = fail ]
  [[ $(field instance.config title) == *"not valid XML"* ]]
}

@test "instance disabled with koha-disable: a warning with koha-enable" {
  sed -i '0,/^#  Include \/etc\/koha\/apache-shared-disable.conf/s##   Include /etc/koha/apache-shared-disable.conf#' "$(site)"
  hc
  [ "$status" -eq 1 ]
  [ "$(st instance.enabled)" = warn ]
  [[ $(field instance.enabled fix) == "sudo koha-enable kohadev"* ]]
}

@test "no Apache site file: a failure" {
  rm "$(site)"
  hc
  [ "$(st instance.apache_site)" = fail ]
}

# ── Web ──────────────────────────────────────────────────────────────────────────────────────────────────────────

@test "Apache stopped: a failure with the start command" {
  STUB_APACHE=down hc
  [ "$(st apache.running)" = fail ]
  [[ $(field apache.running fix) == "sudo systemctl start apache2"* ]]
}

@test "a module off: the failure names exactly the missing modules" {
  rm "$S/apache/mods-enabled/rewrite.load" "$S/apache/mods-enabled/cgi.load"
  hc
  [ "$(st apache.modules)" = fail ]
  [[ $(field apache.modules fix) == "sudo a2enmod rewrite cgi && "* ]]
  [ "$(field apache.modules kb)" = https://kohasolutions.com/knowledge-base/koha-apache-rewriteengine-error ]
}

@test "cgid instead of cgi is accepted" {
  mv "$S/apache/mods-enabled/cgi.load" "$S/apache/mods-enabled/cgid.load"
  hc
  [ "$(st apache.modules)" = ok ]
}

@test "staff interface answers 500: a failure pointing at the 500 article; the OPAC still passes" {
  STUB_HTTP_8080=500 hc
  [ "$(st web.staff)" = fail ]
  [ "$(st web.opac)" = ok ]
  [ "$(field web.staff kb)" = https://kohasolutions.com/knowledge-base/koha-internal-server-error-500 ]
  [[ $(field web.staff fix) == *intranet-error.log* ]]
}

@test "OPAC connects but shows no page in time: a failure about slowness, not about the port" {
  STUB_HTTP_80=slow hc
  [ "$(st web.opac)" = fail ]
  [[ $(field web.opac title) == *"over 10 seconds"* ]]
  [[ $(field web.opac fix) != *ports.conf* ]]
  [ "$(st web.staff)" = ok ]
}

@test "OPAC port not answering: a failure naming the port" {
  STUB_HTTP_80=000 hc
  [ "$(st web.opac)" = fail ]
  [[ $(field web.opac title) == *"port 80"* ]]
}

@test "a redirect (302, e.g. to HTTPS or the login page) counts as answering" {
  STUB_HTTP_80=302 hc
  [ "$(st web.opac)" = ok ]
  [ "$(field web.opac detail)" = "http://library.example.org:80 → 302" ]
}

@test "403 is a warning, not a failure" {
  STUB_HTTP_80=403 hc
  [ "$(st web.opac)" = warn ]
}

@test "ports and HTTPS are read from the instance's own Apache file" {
  sed -i 's#<VirtualHost \*:80>#<VirtualHost *:443>#; s#<VirtualHost \*:8080>#<VirtualHost 192.0.2.10:8443>#' "$(site)"
  sed -i '0,/ServerName library.example.org/s##ServerName library.example.org\n   SSLEngine on#' "$(site)"
  hc
  [ "$(field web.opac detail)" = "https://library.example.org:443 → 200" ]
  [ "$(field web.staff detail)" = "http://library-staff.example.org:8443 → 200" ]
}

# ── Plack ────────────────────────────────────────────────────────────────────────────────────────────────────────

@test "Plack off in Apache: a warning with the three commands that switch it on" {
  sed -i 's#^   Include /etc/koha/apache-shared-\(opac\|intranet\)-plack.conf#\#&#' "$(site)"
  hc
  [ "$(st plack.enabled)" = warn ]
  [ -z "$(st plack.running)" ]
  [[ $(field plack.enabled fix) == *"koha-plack --enable kohadev"* ]]
}

@test "Plack on but not running: a failure (pages would be 502)" {
  STUB_PLACK=down hc
  [ "$(st plack.running)" = fail ]
  [[ $(field plack.running title) == *502* ]]
}

@test "Plack on, proxy_http off: a failure" {
  rm "$S/apache/mods-enabled/proxy_http.load"
  hc
  [ "$(st plack.proxy)" = fail ]
}

@test "502s in the Apache logs: a warning with the count and the last line" {
  cat >>"$S/logs/kohadev/opac-error.log" <<'EOF'
[Tue Dec 08 09:12:01.104 2026] [proxy:error] [pid 811] (111)Connection refused: AH00957: http: attempt to connect to 127.0.0.1:0 (*) failed
[Tue Dec 08 09:12:01.104 2026] [proxy_http:error] [pid 811] [client 203.0.113.5:4410] AH01114: HTTP: failed to make connection to backend: httpd-UDS
EOF
  echo '[Tue Dec 08 09:13:00.001 2026] [core:notice] [pid 1] AH00094: Command line' >>"$S/logs/kohadev/intranet-error.log"
  hc
  [ "$(st plack.recent_502)" = warn ]
  [[ $(field plack.recent_502 title) == *" 2 time(s)"* ]]
  [[ $(field plack.recent_502 detail) == *AH01114* ]]
}

# ── Database ─────────────────────────────────────────────────────────────────────────────────────────────────────

@test "database password wrong: a failure pointing at the access-denied article, and no version check" {
  STUB_DB=denied hc
  [ "$(st db.connect)" = fail ]
  [ "$(field db.connect kb)" = https://kohasolutions.com/knowledge-base/koha-database-access-denied ]
  [[ $(field db.connect detail) == *"Access denied"* ]]
  [ -z "$(st db.version)" ]
}

@test "database server down: says it cannot be reached and how to start it" {
  STUB_DB=down hc
  [[ $(field db.connect title) == *"cannot be reached"* ]]
  [[ $(field db.connect fix) == *"systemctl start mariadb"* ]]
}

@test "database older than the code: update pending, with koha-upgrade-schema" {
  STUB_DB_VERSION=26.0501000 hc
  [ "$(st db.version)" = fail ]
  [ "$(field db.version fix)" = "sudo koha-upgrade-schema kohadev" ]
  [ "$(field db.version kb)" = https://kohasolutions.com/knowledge-base/koha-database-update-loop ]
}

@test "database newer than the code: reported as a downgrade" {
  STUB_DB_VERSION=26.0503000 hc
  [ "$(st db.version)" = fail ]
  [[ $(field db.version title) == *downgraded* ]]
}

@test "database and code agree: ok, naming the version" {
  hc
  [ "$(field db.version title)" = "Database is up to date with Koha 26.05.02.000" ]
}

@test "\"MySQL server has gone away\" in the Plack log: a warning" {
  echo 'DBD::mysql::st execute failed: MySQL server has gone away at /usr/share/koha/lib/C4/Biblio.pm line 1' \
    >>"$S/logs/kohadev/plack-error.log"
  hc
  [ "$(st db.gone_away)" = warn ]
  [[ $(field db.gone_away fix) == *max_allowed_packet* ]]
}

# ── Search: Zebra ────────────────────────────────────────────────────────────────────────────────────────────────

KB=https://kohasolutions.com/knowledge-base

@test "Zebra stopped: a failure with the start command, and its index is not judged" {
  STUB_ZEBRA=down hc
  [ "$status" -eq 2 ]
  [ "$(st search.engine)" = fail ]
  [[ $(field search.engine fix) == "sudo koha-zebra --start kohadev"* ]]
  [ "$(field search.engine kb)" = $KB/koha-rebuild-zebra-index ]
  [ -z "$(st search.index)" ]
}

@test "Zebra index empty while the catalogue has records: a failure with the rebuild command" {
  STUB_ZEBRA_COUNT=0 hc
  [ "$(st search.index)" = fail ]
  [ "$(field search.index detail)" = "0 of 1000 records are indexed." ]
  [ "$(field search.index fix)" = "sudo koha-rebuild-zebra -f -v kohadev" ]
}

@test "a new library with no records: an empty index is right, not a failure" {
  STUB_ZEBRA_COUNT=0 STUB_BIBLIOS=0 hc
  [ "$(st search.index)" = ok ]
}

@test "part of the catalogue not indexed: a warning below 90 %, nothing at 90 %" {
  STUB_ZEBRA_COUNT=899 hc
  [ "$(st search.index)" = warn ]
  STUB_ZEBRA_COUNT=900 hc
  [ "$(st search.index)" = ok ]
}

@test "Zebra gives no count: a warning that says so, never a pass" {
  STUB_ZEBRA_COUNT=none hc
  [ "$(st search.index)" = warn ]
  [[ $(field search.index title) == *"did not say"* ]]
}

@test "Zebra indexer stopped: a failure" {
  STUB_INDEXER=down hc
  [ "$(st search.indexer)" = fail ]
  [ "$(field search.indexer fix)" = "sudo koha-indexer --start kohadev" ]
}

@test "a server that indexes from cron (USE_INDEXER_DAEMON=no) is not told its daemon is down" {
  echo 'USE_INDEXER_DAEMON="no"' >"$S/etc/default/koha-common"
  STUB_INDEXER=down hc
  [ -z "$(st search.indexer)" ]
  [ "$(st search.queue)" = ok ]
}

@test "records waiting over an hour for the index: a warning with how many and since when" {
  STUB_ZEBRAQUEUE=$'42\t2026-12-01 08:00:00' hc
  [ "$(st search.queue)" = warn ]
  [[ $(field search.queue title) == 42* ]]
  [ "$(field search.queue detail)" = "Oldest: 2026-12-01 08:00:00" ]
}

# ── Search: Elasticsearch ────────────────────────────────────────────────────────────────────────────────────────

@test "Elasticsearch healthy: every search check passes and Zebra is not asked" {
  STUB_ENGINE=Elasticsearch STUB_ZEBRA=down STUB_INDEXER=down hc
  [ "$status" -eq 0 ]
  [[ $(field search.engine title) == Elasticsearch* ]]
  [ "$(st search.index)" = ok ]
}

@test "Elasticsearch does not answer: a failure naming the node, without its password" {
  sed -i 's#<server>localhost:9200#<server>https://elastic:s3cret@es.example.org:9200#' "$S/sites/kohadev/koha-conf.xml"
  STUB_ENGINE=Elasticsearch STUB_ES=000 hc
  [ "$(st search.engine)" = fail ]
  [[ $(field search.engine detail) == *es.example.org:9200* ]]
  [[ $output != *s3cret* ]]
  [ "$(field search.engine kb)" = $KB/koha-elasticsearch-setup ]
}

@test "Elasticsearch: one answering node of a cluster is enough" {
  sed -i 's#<server>localhost:9200</server>#<server>es1:9200</server><server>es2:9200</server>#' "$S/sites/kohadev/koha-conf.xml"
  STUB_ENGINE=Elasticsearch STUB_ES_ASKED='url = "http://es2:9200/koha_kohadev_biblios/_count"' hc
  [ "$(st search.engine)" = ok ]
}

@test "Elasticsearch login and HTTPS come from koha-conf.xml" {
  sed -i 's#<index_name>#<userinfo>elastic:pa"ss</userinfo><use_https>1</use_https>&#' "$S/sites/kohadev/koha-conf.xml"
  STUB_ENGINE=Elasticsearch STUB_ES_ASKED=$'user = "elastic:pa\\"ss"\nurl = "https://localhost:9200/' hc
  [ "$(st search.engine)" = ok ]
}

@test "Elasticsearch refuses the login: a failure pointing at userinfo" {
  STUB_ENGINE=Elasticsearch STUB_ES=401 hc
  [ "$(st search.engine)" = fail ]
  [[ $(field search.engine fix) == *userinfo* ]]
}

@test "Elasticsearch answers an error: a failure with the code" {
  STUB_ENGINE=Elasticsearch STUB_ES=503 hc
  [ "$(st search.engine)" = fail ]
  [[ $(field search.engine title) == *"HTTP 503"* ]]
}

@test "Elasticsearch has no index: a failure with the rebuild command" {
  STUB_ENGINE=Elasticsearch STUB_ES=404 hc
  [ "$(st search.index)" = fail ]
  [ "$(field search.index fix)" = "sudo koha-elasticsearch --rebuild -d -v kohadev" ]
}

@test "Elasticsearch chosen but not configured: a failure" {
  sed -i '/<elasticsearch>/,/<\/elasticsearch>/d' "$S/sites/kohadev/koha-conf.xml"
  STUB_ENGINE=Elasticsearch hc
  [ "$(st search.engine)" = fail ]
  [[ $(field search.engine title) == *"does not say where"* ]]
}

@test "Elasticsearch indexer stopped, and its jobs waiting: a failure and a warning" {
  STUB_ENGINE=Elasticsearch STUB_ES_INDEXER=down STUB_ES_QUEUE=$'7\t2026-12-01 08:00:00' hc
  [ "$(st search.indexer)" = fail ]
  [ "$(field search.indexer fix)" = "sudo koha-es-indexer --start kohadev" ]
  [ "$(st search.queue)" = warn ]
}

# ── Background jobs ──────────────────────────────────────────────────────────────────────────────────────────────

@test "one of the two workers stopped: a failure naming exactly that queue" {
  STUB_WORKER_DOWN=long_tasks hc
  [ "$(st jobs.worker)" = fail ]
  [ "$(field jobs.worker detail)" = "Not running for: long_tasks" ]
  [[ $(field jobs.worker fix) == "sudo koha-worker --all-queues --restart kohadev"* ]]
  [ "$(field jobs.worker kb)" = $KB/koha-background-jobs-stuck-new ]
}

@test "jobs waiting over an hour: a warning per queue" {
  STUB_JOBS=$'default\t3\t2026-12-01 08:00:00\nlong_tasks\t1\t2026-12-02 09:00:00' hc
  [ "$status" -eq 1 ]
  [ "$(st jobs.waiting)" = warn ]
  [ "$(field jobs.waiting detail)" = $'queue default: 3 waiting, oldest 2026-12-01 08:00:00\nqueue long_tasks: 1 waiting, oldest 2026-12-02 09:00:00' ]
}

@test "\"an hour ago\" is counted in the instance's own time zone, as Koha writes it" {
  sed -i 's#<timezone></timezone>#<timezone>Pacific/Kiritimati</timezone>#' "$S/sites/kohadev/koha-conf.xml"
  STUB_SQL_LOG=$BATS_TEST_TMPDIR/sql hc
  asked=$(grep -oE "enqueued_on < '[^']+'" "$BATS_TEST_TMPDIR/sql" | head -n 1 | cut -d"'" -f2)
  want=$(TZ=Pacific/Kiritimati date -d '1 hour ago' +%s)
  got=$(TZ=Pacific/Kiritimati date -d "$asked" +%s)
  [ $((want - got)) -ge 0 ] && [ $((want - got)) -lt 60 ]
}

# ── Cron ─────────────────────────────────────────────────────────────────────────────────────────────────────────

@test "cron stopped: a failure with the start command" {
  STUB_CRON=down hc
  [ "$(st cron.running)" = fail ]
  [ "$(field cron.running fix)" = "sudo systemctl enable --now cron" ]
  [ "$(field cron.running kb)" = $KB/koha-cron-jobs-explained ]
}

@test "a schedule file missing: a failure naming exactly that file" {
  rm "$S/etc/cron.d/koha-common"
  hc
  [ "$(st cron.files)" = fail ]
  [ "$(field cron.files detail)" = "Missing or empty: $S/etc/cron.d/koha-common" ]
  [[ $(field cron.files fix) == *"--force-confmiss koha-core "* ]] # the owner dpkg names
  STUB_DPKG=none hc
  [[ $(field cron.files fix) == *"--force-confmiss koha-common "* ]]
}

@test "the daily script not executable (cron skips it silently): a failure with chmod" {
  chmod 644 "$S/etc/cron.daily/koha-common"
  hc
  [ "$(st cron.files)" = fail ]
  [ "$(field cron.files fix)" = "sudo chmod 755 $S/etc/cron.daily/koha-common" ]
}

@test "scheduled jobs last ran 24 hours ago: fine; 25: a warning" {
  STUB_CRON_HOURS=24 hc
  [ "$(st cron.recent)" = ok ]
  STUB_CRON_HOURS=25 hc
  [ "$(st cron.recent)" = warn ]
  [[ $(field cron.recent title) == *"25 hours"* ]]
}

@test "CronjobLog on with nothing in it: a warning; off: nothing is claimed" {
  STUB_CRON_HOURS=NULL hc
  [ "$(st cron.recent)" = warn ]
  STUB_CRON_HOURS=NULL STUB_CRONLOG=0 hc
  [ -z "$(st cron.recent)" ]
}

# ── Mail ─────────────────────────────────────────────────────────────────────────────────────────────────────────

@test "sending switched off: one warning; the waiting notices are not reported as a second problem" {
  rm "$S/varlib/kohadev/email.enabled"
  STUB_PENDING=$'9\t2026-12-01 08:00:00' hc
  [ "$(st mail.enabled)" = warn ]
  [ "$(field mail.enabled fix)" = "sudo koha-email-enable kohadev" ]
  [ -z "$(st mail.pending)" ]
}

@test "mail server refused, unknown name, timeout: a failure that says which" {
  for case in "7:nothing answers" "6:name is not known" "28:no answer in time" "35:does not speak SSL"; do
    STUB_SMTP=${case%%:*} hc
    [ "$(st mail.server)" = fail ]
    [[ $(field mail.server detail) == *"localhost:25"*"${case#*:}"* ]] || { echo "$case"; return 1; }
  done
  [ "$(field mail.server kb)" = $KB/koha-smtp-configuration ]
}

@test "a mail server that answers but dislikes the greeting still counts as answering" {
  STUB_SMTP=8 hc
  [ "$(st mail.server)" = ok ]
}

@test "the mail server: the database default first, then koha-conf.xml, then localhost:25" {
  sed -i '/<smtp_server>/,/<\/smtp_server>/s#<host>localhost#<host>conf.example.org#' "$S/sites/kohadev/koha-conf.xml"
  STUB_SMTP_ROW=$'db.example.org\t465\tssl' STUB_SMTP_URL=smtps://db.example.org:465 hc
  [ "$(st mail.server)" = ok ]
  STUB_SMTP_URL=smtp://conf.example.org:25 hc
  [ "$(st mail.server)" = ok ]
  sed -i '/<smtp_server>/,/<\/smtp_server>/d' "$S/sites/kohadev/koha-conf.xml"
  STUB_SMTP_URL=smtp://localhost:25 hc
  [ "$(st mail.server)" = ok ]
}

@test "notices waiting over an hour: a warning with how many and since when" {
  STUB_PENDING=$'9\t2026-12-01 08:00:00' hc
  [ "$(st mail.pending)" = warn ]
  [[ $(field mail.pending title) == 9* ]]
  [ "$(field mail.pending detail)" = "Oldest: 2026-12-01 08:00:00" ]
}

@test "notices failed: a warning with the count for each reason" {
  STUB_FAILED=$'SENDMAIL\t12\nMISSING_SMS\t2' hc
  [ "$(st mail.failed)" = warn ]
  [ "$(field mail.failed detail)" = $'SENDMAIL: 12\nMISSING_SMS: 2' ]
}

@test "a question the database refuses is reported as not checked, never as a pass" {
  for case in "SearchEngine:search.engine" "FROM biblio:search.index" "zebraqueue:search.queue" "background_jobs:jobs.waiting" \
    "CRONJOBS:cron.recent" "smtp_servers:mail.server" "'pending':mail.pending" "'failed':mail.failed"; do
    STUB_SQL_ERROR=${case%:*} hc
    [ "$(st "${case#*:}")" = warn ] || { echo "$case: $(st "${case#*:}")"; return 1; }
    [[ $(field "${case#*:}" title) == "Could not check"* ]] || { echo "$case"; return 1; }
  done
}

# ── System ───────────────────────────────────────────────────────────────────────────────────────────────────────

@test "disk: 89 % passes, 90 % is a warning naming the disk, 97 % is a failure" {
  STUB_DISK=89 hc
  [ "$(st system.disk)" = ok ]
  STUB_DISK=90 hc
  [ "$(st system.disk)" = warn ]
  [ "$(field system.disk detail)" = "/var: 90 % of its space used" ]
  [[ $(field system.disk fix) == "sudo du -xh --max-depth=3 /var "* ]]
  STUB_DISK=97 hc
  [ "$(st system.disk)" = fail ]
}

@test "disk with room but no inodes left: a failure with the command that finds the small files" {
  STUB_INODES=100 hc
  [ "$(st system.disk)" = fail ]
  [ "$(field system.disk detail)" = "/var: 100 % of its inodes used" ]
  [[ $(field system.disk fix) == *--inodes* ]]
}

@test "df gives no answer: not checked, never a pass" {
  STUB_DISK=none hc
  [ "$(st system.disk)" = warn ]
}

@test "memory: 10 % available passes, 9 % is a warning; cache is not counted as used" {
  sed -i 's/^MemAvailable:.*/MemAvailable: 400000 kB/' "$S/meminfo"
  hc
  [ "$(st system.memory)" = ok ]
  sed -i 's/^MemAvailable:.*/MemAvailable: 390000 kB/' "$S/meminfo"
  hc
  [ "$(st system.memory)" = warn ]
}

@test "Linux killed a process for lack of memory: a warning that names it, even when memory is free now" {
  STUB_KERNEL='Dec 23 kernel: Out of memory: Killed process 4242 (starman worker) total-vm:900kB' hc
  [ "$(st system.memory)" = warn ]
  [[ $(field system.memory detail) == "Last: Killed process 4242 (starman worker)"* ]]
  STUB_KERNEL='kernel: Memory cgroup out of memory: Killed process 77 (mariadbd)' hc # a service at its own limit
  [ "$(field system.memory detail)" = "Last: Killed process 77 (mariadbd)" ]
}

@test "no memory figures: not checked, never a pass" {
  rm "$S/meminfo"
  hc
  [ "$(st system.memory)" = warn ]
}

@test "operating system: ended is a failure, ending within 90 days a warning; LTS date, not the first one" {
  end() { sed -i -E "s/^(13,.*2028-08-09),[^,]*/\1,$(date -d "$1" +%F)/" "$S/distro-info/debian.csv"; }
  end '2 days ago'; hc
  [ "$(st system.os)" = fail ]
  [ "$(field system.os kb)" = $KB/koha-supported-ubuntu-debian-versions ]
  end '60 days'; hc
  [ "$(st system.os)" = warn ]
  end '100 days'; hc
  [ "$(st system.os)" = ok ]
}

@test "operating system without distro-info-data: the built-in dates answer" {
  rm -r "$S/distro-info"
  printf 'PRETTY_NAME="Ubuntu 18.04.6 LTS"\nID=ubuntu\nVERSION_ID="18.04"\n' >"$S/etc/os-release"
  hc
  [ "$(st system.os)" = fail ]
  [ "$(field system.os detail)" = "Ubuntu 18.04.6 LTS, since 2023-05-31." ]
}

@test "Ubuntu's list names a release '22.04 LTS': it is found by its number" {
  printf 'version,codename,series,created,release,eol,eol-server,eol-esm\n22.04 LTS,Jammy,jammy,2021-10-14,2022-04-21,2020-01-01,2099-01-01,2099-01-01\n' >"$S/distro-info/ubuntu.csv"
  printf 'PRETTY_NAME="Ubuntu 22.04"\nID=ubuntu\nVERSION_ID="22.04"\n' >"$S/etc/os-release"
  hc
  [ "$(field system.os detail)" = "Ubuntu 22.04, until 2099-01-01" ]
}

@test "an unknown Debian release, or another system: a warning, no invented date" {
  sed -i 's/VERSION_ID.*/VERSION_ID="99"/' "$S/etc/os-release"
  hc
  [ "$(st system.os)" = warn ]
  [[ $(field system.os fix) == *distro-info-data* ]]
  sed -i 's/^ID=.*/ID=fedora/' "$S/etc/os-release"
  hc
  [[ $(field system.os title) == *"neither"* ]]
}

@test "Koha's age: 24 months passes, 25 is a warning" {
  STUB_MONTH=28-05 hc
  [ "$(st koha.version)" = ok ]
  STUB_MONTH=28-06 hc
  [ "$(st koha.version)" = warn ]
  [ "$(field koha.version detail)" = "Koha 26.05.02.000, 25 months old." ]
}

@test "a development version of Koha (month 06 or 12): a warning" {
  sed -i 's/26.05.02.000/26.06.00.057/' "$S/koha-src/Koha.pm"
  hc
  [ "$(st koha.version)" = warn ]
  [[ $(field koha.version title) == *development* ]]
}

# ── Error logs ───────────────────────────────────────────────────────────────────────────────────────────────────

apache_line() { echo "[$(LC_ALL=C date -d "$1" '+%a %b %d %H:%M:%S.123456 %Y')] [cgi:error] [pid $RANDOM:tid 7] [client 192.0.2.$((RANDOM % 250)):5$RANDOM] $2"; }
koha_line() { echo "[$(date -d "$1" '+%Y/%m/%d %H:%M:%S')] $2"; }

@test "one error logged three times by different readers is one finding with its count, and no reader's address" {
  for n in 1 2 3; do
    apache_line '1 hour ago' "AH01215: stderr from /usr/share/koha/x.pl: Can't locate object method \"$((n > 0))\" at /usr/share/koha/x.pm line 15., referer: http://a/$n"
  done >"$S/logs/kohadev/intranet-error.log"
  hc
  [ "$status" -eq 1 ]
  [ "$(st logs.errors)" = warn ]
  [ "$(field logs.errors detail)" = "3x Can't locate object method \"1\" at /usr/share/koha/x.pm line 15." ]
  [[ $output != *192.0.2.* ]]
  [ "$(field logs.errors fix)" = "sudo tail -n 50 $S/logs/kohadev/intranet-error.log" ]
  [ "$(field logs.errors kb)" = $KB/koha-internal-server-error-500 ]
}

@test "the same error about different records is grouped" {
  { koha_line '1 hour ago' "[WARN] DBD::mysql::st execute failed: Duplicate entry '1041' for key"
    koha_line '1 hour ago' "[WARN] DBD::mysql::st execute failed: Duplicate entry '2042' for key"; } >"$S/logs/kohadev/opac-error.log"
  hc
  [ "$(field logs.errors detail)" = "2x DBD::mysql::st execute failed: Duplicate entry 'N' for key" ]
}

@test "errors older than a day are not reported, in both date formats, with the undated line that follows them" {
  { koha_line '2 days ago' "[ERROR] old"; echo "Can't open old thing"; } >"$S/logs/kohadev/opac-error.log"
  apache_line '25 hours ago' "Can't open old thing" >"$S/logs/kohadev/intranet-error.log"
  hc
  [ "$(st logs.errors)" = ok ]
  koha_line '23 hours ago' "[ERROR] new" >>"$S/logs/kohadev/opac-error.log"
  hc
  [ "$(field logs.errors detail)" = "1x new" ]
}

@test "Plack's undated lines count while its log is being written, not when it is old" {
  echo "Can't open /var/log/x (Permission denied) at File.pm line 3." >"$S/logs/kohadev/plack-error.log"
  hc
  [ "$(st logs.errors)" = warn ]
  touch -d '2 days ago' "$S/logs/kohadev/plack-error.log"
  hc
  [ "$(st logs.errors)" = ok ]
}

@test "harmless Perl warnings, and errors with a check of their own, are not reported here" {
  { apache_line '1 hour ago' 'AH01215: stderr from /x.pl: Use of uninitialized value $a in concatenation at /x.pm line 3.'
    apache_line '1 hour ago' 'DBD::mysql::st execute failed: MySQL server has gone away'; } >"$S/logs/kohadev/intranet-error.log"
  hc
  [ "$(st logs.errors)" = ok ]
  [ "$(st db.gone_away)" = warn ]
}

@test "many kinds of error: the five most frequent, then how many more" {
  { for w in a b c d e f g; do koha_line '1 hour ago' "[ERROR] kind $w"; done; koha_line '1 hour ago' "[ERROR] kind g"; } >"$S/logs/kohadev/opac-error.log"
  hc
  [[ $(field logs.errors detail) == "2x kind g"* ]]
  [[ $(field logs.errors detail) == *"… and 2 more" ]]
}

# ── Backups ──────────────────────────────────────────────────────────────────────────────────────────────────────

@test "no backup: a failure with koha-dump" {
  rm -r "$S/spool"
  hc
  [ "$(st backup.recent)" = fail ]
  [[ $(field backup.recent fix) == "sudo koha-dump kohadev"* ]]
  [ "$(field backup.recent kb)" = $KB/koha-backup-and-restore-koha-dump ]
}

@test "backup age: 47 hours passes, 3 days is a warning, 8 days a failure" {
  B=$S/spool/kohadev/kohadev-2026-12-24.sql.gz
  backup "$B" '47 hours ago'; hc
  [ "$(st backup.recent)" = ok ]
  backup "$B" '3 days ago'; hc
  [ "$(st backup.recent)" = warn ]
  [[ $(field backup.recent title) == *"3 days old"* ]]
  backup "$B" '8 days ago'; hc
  [ "$(st backup.recent)" = fail ]
}

@test "a fresh copy of the configuration does not hide an old database backup" {
  backup "$S/spool/kohadev/kohadev-2026-12-24.sql.gz" '8 days ago'
  backup "$S/spool/kohadev/kohadev-2026-12-24.tar.gz" '1 hour ago'
  hc
  [ "$(st backup.recent)" = fail ]
}

@test "the newest backup is an empty dump: a failure, although an older good one exists" {
  head -c 20 /dev/zero >"$S/spool/kohadev/kohadev-2026-12-25.sql.gz"
  hc
  [ "$(st backup.recent)" = fail ]
  [ "$(field backup.recent title)" = "The newest backup is empty" ]
}

@test "backups in <backupdir>, and koha-backup's encrypted archives, are found too" {
  rm -r "$S/spool"
  backup "$S/backups/kohadev/kohadev-2026-12-24T010203Z.tar.age" '1 hour ago'; hc
  [ "$(st backup.recent)" = ok ]
  rm -r "$S/backups"
  sed -i "s#<config>#<config><backupdir>$S/elsewhere</backupdir>#" "$S/sites/kohadev/koha-conf.xml"
  backup "$S/elsewhere/kohadev-2026-12-24.sql.gz" '1 hour ago'; hc
  [ "$(st backup.recent)" = ok ]
}

# ── Helpers ──────────────────────────────────────────────────────────────────────────────────────────────────────

@test "khc_version_num follows Koha::Installer::TransformToNum" {
  . "$ROOT/koha-health-check.sh"
  [ "$(khc_version_num 26.05.02.000)" = 26.0502000 ]
  [ "$(khc_version_num 24.11.10.003)" = 24.1110003 ]
}

@test "json_str escapes quotes, backslashes, newlines, tabs and drops other control characters" {
  . "$ROOT/koha-health-check.sh"
  [ "$(json_str $'a"b\\c\nd\te\x01f')" = '"a\"b\\c\nd\tef"' ]
}
