#!/usr/bin/env bash
# koha-health-check: diagnose a Koha server in one command, and say how to fix each problem it finds.
#
#   sudo bash koha-health-check.sh               every instance on this server
#   sudo bash koha-health-check.sh mylib         one instance (several names may be given)
#   sudo bash koha-health-check.sh --json        machine-readable report, for monitoring
#
# Exit code: 0 all checks passed · 1 warnings only · 2 at least one failure · 3 the tool itself was misused.
#
# It is READ-ONLY. It never starts, stops, writes or repairs anything; every fix is printed for a person to run.
# How it is built and why: docs/DESIGN.md. Adding a check: one file in checks/ (see "Adding a check" there).
#
#: Tool | `server.root` | the tool is not run as root, so some files cannot be read (⚠) |
#: Tool | `instance.exists` | the instance named on the command line does not exist |
#
# Copyright (c) 2026 Koha Solutions. MIT licence (see LICENSE).

set -uo pipefail # no -e: a check that fails is a finding to report, not a reason to stop

KHC_VERSION=1.0.0
KHC_HOME=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)
KHC_KB=https://kohasolutions.com/knowledge-base

# Where Koha lives. Overridable only so the unit tests can point the tool at fixtures; on a server leave them alone.
: "${KHC_SITES:=/etc/koha/sites}"
: "${KHC_APACHE:=/etc/apache2}"
: "${KHC_LOGS:=/var/log/koha}"
: "${KHC_VARLIB:=/var/lib/koha}"
: "${KHC_ETC:=/etc}" # cron.d, cron.daily, cron.hourly, default, os-release
: "${KHC_SPOOL:=/var/spool/koha}"
: "${KHC_BACKUPS:=/var/backups/koha}"
: "${KHC_MEMINFO:=/proc/meminfo}"
: "${KHC_DISTRO_INFO:=/usr/share/distro-info}"
: "${KHC_FUNCTIONS:=/usr/share/koha/bin/koha-functions.sh}"
: "${KHC_TIMEOUT:=15}" # seconds any one external command may take

# ── Results ──────────────────────────────────────────────────────────────────────────────────────────────────────
# One row per finding, kept in parallel arrays (bash 4 has no records). Written only through khc_result.
R_STATUS=() R_ID=() R_SCOPE=() R_TITLE=() R_DETAIL=() R_FIX=() R_KB=()

# khc_result STATUS ID TITLE [DETAIL] [FIX] [KB-SLUG]
#   STATUS  ok | warn | fail
#   ID      stable dotted id, e.g. plack.running: monitoring keys on it, so never rename one
#   TITLE   one line a librarian understands, saying what IS (not what was tested)
#   DETAIL  the evidence: a value, a log line, a count
#   FIX     the command(s) that fix it, ready to paste
#   KB      slug of the knowledge-base article that explains it
khc_result() {
  local status=$1 id=$2 title=$3 detail=${4:-} fix=${5:-} kb=${6:-}
  case $status in ok | warn | fail) ;; *) khc_die "check $id reported an unknown status '$status'" ;; esac
  R_STATUS+=("$status") R_ID+=("$id") R_SCOPE+=("$KHC_SCOPE") R_TITLE+=("$title")
  R_DETAIL+=("$detail") R_FIX+=("$fix") R_KB+=("$kb")
}

khc_die() {
  printf 'koha-health-check: %s\n' "$*" >&2
  exit 3
}

# ── Check registry ───────────────────────────────────────────────────────────────────────────────────────────────
# A check file in checks/ registers its functions; the engine decides when they run. `server` checks run once,
# `instance` checks once per Koha instance with the instance name as $1. Files run in name order (10-, 20-, …).
CHECKS_SERVER=() CHECKS_INSTANCE=()
khc_register() {
  case $1 in
    server) CHECKS_SERVER+=("$2") ;;
    instance) CHECKS_INSTANCE+=("$2") ;;
    *) khc_die "khc_register: unknown scope '$1' for $2" ;;
  esac
}

# ── Helpers every check may use ──────────────────────────────────────────────────────────────────────────────────

# Run a command with the time limit. Output and exit code are the command's; 124 means it timed out.
khc_run() { timeout "$KHC_TIMEOUT" "$@"; }

# A value from an instance's koha-conf.xml: khc_conf mylib config/database
khc_conf() {
  khc_run xmlstarlet sel -t -v "yazgfs/$2" "$KHC_SITES/$1/koha-conf.xml" 2>/dev/null
}

# The instance's Apache site file, found the way Koha's get_apache_config_for finds it.
khc_apache_site() {
  local f
  for f in "$KHC_APACHE/sites-available/$1.conf" "$KHC_APACHE/sites-available/$1"; do
    [ -f "$f" ] && { printf '%s\n' "$f"; return 0; }
  done
  return 1
}

# The last N lines of the instance's logs that match an extended regex, oldest first. Missing logs are skipped.
khc_log_grep() { # instance regex [lines=2000] log-name…
  local inst=$1 re=$2 n=$3 f
  shift 3
  for f in "$@"; do
    [ -r "$KHC_LOGS/$inst/$f" ] && tail -n "$n" "$KHC_LOGS/$inst/$f" | grep -E -- "$re"
  done
  return 0
}

# Koha's own numeric version, the rule of Koha::Installer::TransformToNum: 26.05.02.000 → 26.0502000.
khc_version_num() { sed -E 's/^([^.]*\.[^.]*)\.([^.]*)\.([^.]*)$/\1\2\3/' <<<"$1"; }

# Ask the instance's database. The rows go to KHC_ANSWER (tab-separated, no header). If the question fails, that is
# reported as a warning under ID and the function returns 1: "could not check" must never read as "all is well".
# Not called in $( ), where the finding would be lost with the subshell.
KHC_ANSWER=''
khc_query() { # instance id what-was-asked sql
  if KHC_ANSWER=$(khc_sql "$1" "$4" 2>&1); then return 0; fi
  khc_result warn "$2" "Could not check $3" "$(head -n 1 <<<"$KHC_ANSWER" | cut -c1-200)"
  return 1
}

# A past moment as Koha writes it: in the instance's own time zone (koha-conf.xml), else the server's.
# khc_ago mylib '1 hour' → 2026-12-08 13:05:00
khc_ago() {
  local tz
  tz=$(khc_conf "$1" config/timezone)
  if [ -n "$tz" ]; then TZ=$tz date -d "$2 ago" '+%F %T'; else date -d "$2 ago" '+%F %T'; fi
}

khc_has_koha_functions() { [ -r "$KHC_FUNCTIONS" ]; }

# Runs one of Koha's own helpers: khc_koha is_plack_running mylib. Always through here: Koha's functions are not
# written for "set -u" (its systemd helper reads an optional argument that is not there), and would stop half way,
# which looks like "not running". The parentheses keep the setting inside.
khc_koha() { (set +u; "$@") 2>/dev/null; }

# ── Output ───────────────────────────────────────────────────────────────────────────────────────────────────────

json_str() { # a JSON string literal (RFC 8259 escapes; other control characters dropped)
  local s=$1
  s=${s//\\/\\\\} s=${s//\"/\\\"} s=${s//$'\n'/\\n} s=${s//$'\r'/\\r} s=${s//$'\t'/\\t}
  s=${s//[[:cntrl:]]/} # in bash itself: a process per field made a report take seconds
  printf '"%s"' "$s"
}

print_json() {
  local i n=${#R_ID[@]} sep=''
  printf '{"tool":"koha-health-check","version":%s,"host":%s,"checked_at":%s,' \
    "$(json_str "$KHC_VERSION")" "$(json_str "$(hostname -f 2>/dev/null || uname -n)")" "$(json_str "$STARTED")"
  printf '"summary":{"ok":%d,"warn":%d,"fail":%d},"results":[' "$N_OK" "$N_WARN" "$N_FAIL"
  for ((i = 0; i < n; i++)); do
    printf '%s{"id":%s,"scope":%s,"status":%s,"title":%s,"detail":%s,"fix":%s,"kb":%s}' "$sep" \
      "$(json_str "${R_ID[i]}")" "$(json_str "${R_SCOPE[i]}")" "$(json_str "${R_STATUS[i]}")" \
      "$(json_str "${R_TITLE[i]}")" "$(json_str "${R_DETAIL[i]}")" "$(json_str "${R_FIX[i]}")" \
      "$(json_str "${R_KB[i]:+$KHC_KB/${R_KB[i]}}")"
    sep=,
  done
  printf ']}\n'
}

print_text() {
  local i n=${#R_ID[@]} scope='' mark colour reset='' line
  local m_ok='✓' m_warn='⚠' m_fail='✗'
  [ "$ASCII" = 1 ] && m_ok='OK  ' m_warn='WARN' m_fail='FAIL'
  [ "$COLOUR" = 1 ] && reset=$'\e[0m'
  printf 'koha-health-check %s · %s · %s\n' "$KHC_VERSION" "$(hostname -f 2>/dev/null || uname -n)" "$STARTED"
  for ((i = 0; i < n; i++)); do
    if [ "${R_SCOPE[i]}" != "$scope" ]; then
      scope=${R_SCOPE[i]}
      if [ "$scope" = server ]; then printf '\nServer\n'; else printf '\nInstance %s\n' "$scope"; fi
    fi
    case ${R_STATUS[i]} in
      ok) mark=$m_ok colour=$'\e[32m' ;;
      warn) mark=$m_warn colour=$'\e[33m' ;;
      fail) mark=$m_fail colour=$'\e[31m' ;;
    esac
    [ "$COLOUR" = 1 ] || colour=''
    printf '  %s%s%s %s' "$colour" "$mark" "$reset" "${R_TITLE[i]}"
    [ "${R_STATUS[i]}" = ok ] && [ -n "${R_DETAIL[i]}" ] && printf ' (%s)' "${R_DETAIL[i]}"
    printf '\n'
    [ "${R_STATUS[i]}" = ok ] && continue
    [ -n "${R_DETAIL[i]}" ] && while IFS= read -r line; do printf '      %s\n' "$line"; done <<<"${R_DETAIL[i]}"
    [ -n "${R_FIX[i]}" ] && while IFS= read -r line; do printf '      Fix:  %s\n' "$line"; done <<<"${R_FIX[i]}"
    [ -n "${R_KB[i]}" ] && printf '      Read: %s/%s\n' "$KHC_KB" "${R_KB[i]}"
  done
  printf '\n%d passed, %d warning%s, %d failure%s\n' "$N_OK" "$N_WARN" "$([ "$N_WARN" = 1 ] || echo s)" \
    "$N_FAIL" "$([ "$N_FAIL" = 1 ] || echo s)"
}

usage() {
  cat <<'EOF'
koha-health-check: diagnose a Koha server in one command, and say how to fix each problem it finds.

  sudo bash koha-health-check.sh               every instance on this server
  sudo bash koha-health-check.sh mylib         one instance (several names may be given)
  sudo bash koha-health-check.sh --json        machine-readable report, for monitoring

Exit code: 0 all checks passed, 1 warnings only, 2 at least one failure, 3 the tool itself was misused.
It is read-only: every fix is printed for a person to run.

Options:
  --json        print one JSON object instead of the text report
  --ascii       OK/WARN/FAIL instead of ✓ ⚠ ✗
  --no-colour   no colours (also: the NO_COLOR environment variable, or output that is not a terminal)
  --version     print the version
  -h, --help    this help
EOF
}

# ── Main ─────────────────────────────────────────────────────────────────────────────────────────────────────────
main() {
  JSON=0 ASCII=0 COLOUR=1
  local names=() a
  for a in "$@"; do
    case $a in
      --json) JSON=1 ;;
      --ascii) ASCII=1 ;;
      --no-colour | --no-color) COLOUR=0 ;;
      --version) echo "koha-health-check $KHC_VERSION"; exit 0 ;;
      -h | --help) usage; exit 0 ;;
      -*) usage >&2; khc_die "unknown option $a" ;;
      *) names+=("$a") ;;
    esac
  done
  { [ -n "${NO_COLOR:-}" ] || [ ! -t 1 ] || [ "$JSON" = 1 ]; } && COLOUR=0
  [[ ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} =~ [Uu][Tt][Ff]-?8 ]] || ASCII=1
  STARTED=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # build:checks (tools/build.sh puts the check files here, so the released tool is one file)
  local f
  for f in "$KHC_HOME"/checks/*.sh; do
    # shellcheck source=/dev/null
    . "$f"
  done
  # build:end

  # Koha's own helpers decide whether a service is running (systemd or SysV, exactly as Koha decides).
  if khc_has_koha_functions; then
    # shellcheck source=/dev/null
    . "$KHC_FUNCTIONS"
  fi

  KHC_SCOPE=server
  if [ "$(id -u)" != 0 ]; then
    khc_result warn server.root "Not run as root: some files cannot be read, so some checks may be wrong" \
      "Running as $(id -un)." "sudo bash $([ -f "$0" ] && echo "$0" || echo koha-health-check.sh) $*"
  fi
  local c
  for c in "${CHECKS_SERVER[@]}"; do "$c"; done

  # Which instances: the ones named, or every instance Koha knows (the directories of /etc/koha/sites).
  local inst
  if [ ${#names[@]} = 0 ] && [ -d "$KHC_SITES" ]; then
    while IFS= read -r inst; do names+=("$inst"); done < <(find -L "$KHC_SITES" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
  fi
  for inst in "${names[@]}"; do
    KHC_SCOPE=$inst
    if [ ! -d "$KHC_SITES/$inst" ]; then
      khc_result fail instance.exists "There is no Koha instance called '$inst'" \
        "No directory $KHC_SITES/$inst." "sudo koha-list    # the instances on this server"
      continue
    fi
    for c in "${CHECKS_INSTANCE[@]}"; do
      "$c" "$inst" || break # a check returns non-zero when the checks after it cannot mean anything
    done
  done

  N_OK=0 N_WARN=0 N_FAIL=0
  local s
  for s in "${R_STATUS[@]}"; do
    case $s in ok) N_OK=$((N_OK + 1)) ;; warn) N_WARN=$((N_WARN + 1)) ;; fail) N_FAIL=$((N_FAIL + 1)) ;; esac
  done
  if [ "$JSON" = 1 ]; then print_json; else print_text; fi
  [ "$N_FAIL" -gt 0 ] && return 2
  [ "$N_WARN" -gt 0 ] && return 1
  return 0
}

# Sourced by the unit tests (to call one helper), run by everyone else.
if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
  main "$@"
  exit $?
fi
