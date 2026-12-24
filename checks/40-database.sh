# shellcheck shell=bash
# Database: can the instance reach its database, and does the database match the Koha code?
#
#: Database | `db.connect` | Koha cannot log in, or the database server cannot be reached | [Access denied](koha-database-access-denied)
#: Database | `db.version` | Koha was upgraded but the database was not (or the reverse) | [Update loop](koha-database-update-loop)
#: Database | `db.gone_away` | "MySQL server has gone away" in the logs | [Gone away](koha-mysql-server-gone-away)
#
# The connection is made with koha-mysql, Koha's own command, so the user, password, host and TLS settings are
# exactly the ones Koha uses (from koha-conf.xml). Only SELECT statements are sent.
#
# "Update pending" is Koha's own rule: the code version in Koha.pm, put through Koha::Installer::TransformToNum,
# against systempreferences.Version. Lower in the database = updates waiting; higher = the code was downgraded.

khc_register instance check_database

khc_sql() { # instance sql → rows, tab-separated, no header; stderr kept for the caller
  khc_run koha-mysql "$1" -N -B -e "$2"
}

# The code's version, from the Koha.pm this instance runs (package install or git install).
khc_code_version() {
  local dir f
  dir=$(khc_conf "$1" config/intranetdir)
  for f in "$dir/Koha.pm" "$dir/../../lib/Koha.pm" /usr/share/koha/lib/Koha.pm; do
    # shellcheck disable=SC2016  # matches the literal "$VERSION =" line in Koha.pm, not a shell variable
    [ -r "$f" ] && { sed -nE 's/^[[:space:]]*\$VERSION[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p' "$f" | head -n 1; return 0; }
  done
  return 1
}

check_database() {
  local inst=$1 out
  if ! command -v koha-mysql >/dev/null 2>&1; then
    return 0 # koha.installed already failed
  fi
  if ! out=$(khc_sql "$inst" 'SELECT VERSION()' 2>&1); then
    local host
    host=$(khc_conf "$inst" config/hostname)
    case $out in
      *"Access denied"*)
        khc_result fail db.connect "Koha's database user cannot log in" "$(head -n 1 <<<"$out")" \
          "sudo xmlstarlet sel -t -v yazgfs/config/user $KHC_SITES/$inst/koha-conf.xml    # the user and password must match MySQL's" \
          koha-database-access-denied ;;
      *"Can't connect"* | *"Unknown MySQL server host"* | *"No such file"*)
        khc_result fail db.connect "The database server cannot be reached" "$(head -n 1 <<<"$out") (host: ${host:-?})" \
          $'sudo systemctl status mariadb --no-pager    # or mysql\nsudo systemctl start mariadb' \
          koha-database-access-denied ;;
      *)
        khc_result fail db.connect "Koha cannot open its database" "$(head -n 2 <<<"$out")" \
          "sudo koha-mysql $inst    # try it by hand" koha-database-access-denied ;;
    esac
    return 1 # nothing after this can be checked
  fi
  khc_result ok db.connect "Database answers" "$(head -n 1 <<<"$out")"

  local db code
  db=$(khc_sql "$inst" "SELECT value FROM systempreferences WHERE variable='Version'" 2>/dev/null | head -n 1)
  if code=$(khc_code_version "$inst") && [ -n "$code" ] && [ -n "$db" ]; then
    local want
    want=$(khc_version_num "$code")
    if [ "$db" = "$want" ]; then
      khc_result ok db.version "Database is up to date with Koha $code"
    elif awk -v a="$db" -v b="$want" 'BEGIN { exit !(a + 0 < b + 0) }'; then
      khc_result fail db.version "Koha was upgraded but its database was not: staff see the update screen" \
        "Database $db, code $code ($want)." "sudo koha-upgrade-schema $inst" koha-database-update-loop
    else
      khc_result fail db.version "The database is newer than the Koha code: Koha was downgraded" \
        "Database $db, code $code ($want)." \
        "apt policy koha-common    # reinstall the version the database was upgraded to, or restore a matching backup" \
        koha-database-update-loop
    fi
  else
    khc_result warn db.version "Could not compare the database version with the Koha code" \
      "Database: ${db:-unknown}; Koha.pm: ${code:-not found}."
  fi

  local gone
  gone=$(khc_log_grep "$inst" 'MySQL server has gone away|Lost connection to MySQL' 2000 \
    plack-error.log opac-error.log intranet-error.log)
  if [ -n "$gone" ]; then
    khc_result warn db.gone_away "\"MySQL server has gone away\" appears $(wc -l <<<"$gone" | tr -d ' ') time(s) in the logs" \
      "Last: $(tail -n 1 <<<"$gone" | cut -c1-200)" \
      "sudo koha-mysql $inst -e \"SHOW VARIABLES WHERE Variable_name IN ('max_allowed_packet','wait_timeout')\"" \
      koha-mysql-server-gone-away
  fi
  return 0
}
