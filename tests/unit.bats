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
  export PATH="$ROOT/tests/stubs:$ROOT/tests/.cache/bin:$PATH" LANG=C.UTF-8
  unset STUB_APACHE STUB_HTTP STUB_DB STUB_DB_VERSION STUB_PLACK NO_COLOR
}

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
    plack.running db.connect db.version; do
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
  mkdir "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\ncase "$1" in -u) echo 1000 ;; -un) echo librarian ;; esac\n' > "$BATS_TEST_TMPDIR/bin/id"
  chmod +x "$BATS_TEST_TMPDIR/bin/id"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" hc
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
  [ "$(field db.gone_away kb)" = https://kohasolutions.com/knowledge-base/koha-mysql-server-gone-away ]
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
