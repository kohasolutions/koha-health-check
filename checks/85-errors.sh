# shellcheck shell=bash
# Errors: what went wrong in Koha's own logs during the last day, grouped, most frequent first.
#
#: Errors | `logs.errors` | serious errors in the instance's logs in the last 24 hours, the same ones grouped and counted (⚠) | [500 error](koha-internal-server-error-500)
#
# A healthy Koha writes many harmless lines (Perl's "uninitialized value" and the like), and Apache files them all
# under "error". So a line counts by what it SAYS, not by its level. "Gone away" and unreachable Plack have checks of
# their own (db.gone_away, plack.recent_502) and are not repeated here.

khc_register instance check_log_errors

KHC_ERROR_RE='Can.t (open|locate|load|call|connect|use|exec)|DBD::|DBIx::Class|Koha::Exceptions|Permission denied|No space left|Out of memory|End of script output before headers|Compilation failed|syntax error|[Tt]emplate process failed|\[(ERROR|FATAL)\]'
KHC_ERROR_ELSEWHERE='gone away|Lost connection to MySQL|AH01114|AH00957|AH01102'

# Reads log lines; prints those written since CUTOFF (YYYYmmddHHMMSS). Apache dates its lines "[Thu Dec 24 03:35:28.16
# 2026]", Koha's logger "[2026/12/24 03:35:28]", and Plack not at all: such a line belongs to the dated one before it,
# or counts as recent when there is none (the caller only passes files written within the day).
khc_lines_since() {
  awk -v cutoff="$1" '
    BEGIN { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " "); for (i in m) mon[m[i]] = sprintf("%02d", i); keep = 1 }
    /^\[[A-Z][a-z][a-z] [A-Z][a-z][a-z] +[0-9]+ [0-9][0-9]:[0-9][0-9]:[0-9][0-9]/ {
      t = $4; gsub(/:/, "", t); y = $5; sub(/\].*/, "", y)
      keep = (y mon[$2] sprintf("%02d", $3) substr(t, 1, 6) >= cutoff "") }
    /^\[[0-9][0-9][0-9][0-9]\/[0-9][0-9]\/[0-9][0-9] / {
      t = substr($0, 2, 19); gsub(/[^0-9]/, "", t); keep = (t "" >= cutoff "") }
    keep'
}

# Strips what makes two reports of one error look different: date, process, client, address, record numbers. File
# names and "line 151." stay: they are what a person searches for.
khc_same_error() {
  sed -E -e 's/^(\[[^]]*\] *)+//' -e 's/AH[0-9]+: //' -e 's/^stderr from [^ ]*: //' -e 's/, referer: .*//' \
    -e 's/0x[0-9a-f]+/N/g' -e "s/([ =('])[0-9]+([]),;:' ]|\$)/\\1N\\2/g" | cut -c1-200
}

check_log_errors() {
  local inst=$1 f files=() all='' n found
  for f in plack-error plack-opac-error plack-intranet-error plack-api-error opac-error intranet-error api-error \
    worker-error indexer-error; do
    f=$KHC_LOGS/$inst/$f.log
    [ -r "$f" ] || continue
    [ -n "$(find "$f" -mmin -1440 -size +0 2>/dev/null)" ] || continue
    found=$(tail -n 2000 "$f" | khc_lines_since "$(date -d '24 hours ago' +%Y%m%d%H%M%S)" |
      grep -aE -- "$KHC_ERROR_RE" | grep -avE -- "$KHC_ERROR_ELSEWHERE" | khc_same_error)
    [ -n "$found" ] && { all+=$found$'\n'; files+=("$f"); }
  done
  if [ -z "$all" ]; then
    khc_result ok logs.errors "No serious error in Koha's logs in the last 24 hours"
    return 0
  fi
  all=$(printf '%s' "$all" | sort | uniq -c | sort -k1,1rn -k2 | sed -E 's/^ *([0-9]+) /\1x /')
  n=$(wc -l <<<"$all" | tr -d ' ')
  khc_result warn logs.errors "Koha logged $n kind(s) of serious error in the last 24 hours" \
    "$(head -n 5 <<<"$all")$([ "$n" -gt 5 ] && printf '\n… and %d more' $((n - 5)))" \
    "sudo tail -n 50 ${files[*]}" koha-internal-server-error-500
  return 0
}
