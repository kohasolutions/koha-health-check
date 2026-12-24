# shellcheck shell=bash
# Backups: is there a recent copy of the database on this server?
#
#: Backups | `backup.recent` | no database backup on this server, the newest is over 7 days old or empty (✗); over 2 days old (⚠) | [Backup and restore](koha-backup-and-restore-koha-dump)
#
# Koha's nightly job (koha-run-backups) writes NAME-DATE.sql.gz, the database, and NAME-DATE.tar.gz, configuration and
# logs. Only the first can bring a library back, so only it counts. Looked for in /var/spool/koha/NAME, in <backupdir>
# from koha-conf.xml, and where github.com/kohasolutions/koha-backup keeps its archives. The tool cannot see copies on
# another machine, nor whether a copy can be restored: only restoring one proves that.

khc_register instance check_backup

check_backup() {
  local inst=$1 newest when size file hours dirs=() d fix kb=koha-backup-and-restore-koha-dump
  fix="sudo koha-dump $inst    # makes one now"
  for d in "$KHC_SPOOL/$inst" "$(khc_conf "$inst" config/backupdir)" "$KHC_BACKUPS/$inst"; do
    [ -n "$d" ] && [ -d "$d" ] && dirs+=("$d")
  done
  [ ${#dirs[@]} -gt 0 ] && newest=$(khc_run find "${dirs[@]}" -maxdepth 1 -type f \
    \( -name "$inst-[0-9]*.sql.gz" -o -name "$inst-[0-9]*Z.tar" -o -name "$inst-[0-9]*Z.tar.age" \) \
    -printf '%T@ %s %p\n' 2>/dev/null | sort -rn | head -n 1)
  if [ -z "${newest:-}" ]; then
    khc_result fail backup.recent "There is no backup of this library's database on this server" \
      "Looked in: $KHC_SPOOL/$inst, <backupdir>, $KHC_BACKUPS/$inst" "$fix" "$kb"
    return 0
  fi
  read -r when size file <<<"$newest"
  hours=$((($(date +%s) - ${when%.*}) / 3600))
  if [ "$size" -lt 1000 ]; then # mysqldump that failed still leaves a small, valid .gz
    khc_result fail backup.recent "The newest backup is empty" "$file: $size bytes" "$fix" "$kb"
  elif [ "$hours" -gt 168 ]; then
    khc_result fail backup.recent "The newest backup is $((hours / 24)) days old" "$file" "$fix" "$kb"
  elif [ "$hours" -gt 48 ]; then
    khc_result warn backup.recent "The newest backup is $((hours / 24)) days old; Koha makes one every night" "$file" "$fix" "$kb"
  else
    khc_result ok backup.recent "There is a recent backup of the database" "$hours hours old"
  fi
  return 0
}
