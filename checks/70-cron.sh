# shellcheck shell=bash
# Cron: will Koha's scheduled jobs (notices, fines, renewals, backups) run, and did they?
#
#: Cron | `cron.running`, `cron.files` | cron is not running; Koha's schedule is missing, or not executable, which cron skips silently | [Cron jobs](koha-cron-jobs-explained)
#: Cron | `cron.recent` | no scheduled job ran in the last 24 hours (⚠). Only when the system preference `CronjobLog` is on | [Cron jobs](koha-cron-jobs-explained)
#
# The packages install three files. cron.d is read by cron itself; the daily and hourly ones are scripts, which
# cron skips WITHOUT a message when they are not executable. Koha records each run in action_logs only while the
# system preference CronjobLog is on; when it is off there is no evidence either way, so nothing is claimed.

khc_register server check_cron_running
khc_register server check_cron_files
khc_register instance check_cron_recent

check_cron_running() {
  if pgrep -x cron >/dev/null 2>&1 || pgrep -x crond >/dev/null 2>&1; then
    khc_result ok cron.running "Cron, which starts Koha's scheduled jobs, is running"
  else
    khc_result fail cron.running "Cron is not running: no notices, fines, renewals or nightly backups" "" \
      "sudo systemctl enable --now cron" koha-cron-jobs-explained
  fi
  return 0
}

check_cron_files() {
  local missing=() off=() f
  khc_has_koha_functions || return 0 # koha.installed already failed
  [ -s "$KHC_ETC/cron.d/koha-common" ] || missing+=("$KHC_ETC/cron.d/koha-common")
  for f in "$KHC_ETC/cron.hourly/koha-common" "$KHC_ETC/cron.daily/koha-common"; do
    if [ ! -s "$f" ]; then missing+=("$f"); elif [ ! -x "$f" ]; then off+=("$f"); fi
  done
  if [ ${#missing[@]} -gt 0 ]; then
    # The package that owns them changed between Koha releases (koha-common, later koha-core), so dpkg is asked.
    local pkg
    pkg=$(khc_run dpkg -S "${missing[0]}" 2>/dev/null | head -n 1 | cut -d: -f1)
    khc_result fail cron.files "Koha's schedule is missing, so some of its jobs never run" \
      "Missing or empty: ${missing[*]}" \
      "sudo apt install --reinstall -o Dpkg::Options::=--force-confmiss ${pkg:-koha-common}    # puts missing files back" \
      koha-cron-jobs-explained
  fi
  if [ ${#off[@]} -gt 0 ]; then
    khc_result fail cron.files "Cron silently skips part of Koha's schedule: the file is not executable" \
      "${off[*]}" "sudo chmod 755 ${off[*]}" koha-cron-jobs-explained
  fi
  [ ${#missing[@]} = 0 ] && [ ${#off[@]} = 0 ] && khc_result ok cron.files "Koha's schedule is installed" "cron.d, hourly, daily"
  return 0
}

check_cron_recent() {
  local inst=$1 hours
  command -v koha-mysql >/dev/null 2>&1 || return 0
  khc_query "$inst" cron.recent "when the scheduled jobs last ran" \
    "SELECT value FROM systempreferences WHERE variable='CronjobLog'" || return 0
  [ "$KHC_ANSWER" = 1 ] || return 0
  khc_query "$inst" cron.recent "when the scheduled jobs last ran" \
    "SELECT TIMESTAMPDIFF(HOUR, MAX(timestamp), NOW()) FROM action_logs WHERE module = 'CRONJOBS'" || return 0
  hours=$KHC_ANSWER
  if [ "$hours" = NULL ]; then
    khc_result warn cron.recent "Koha has no record of any scheduled job running" "CronjobLog is on, and its log is empty." \
      "sudo journalctl -u cron -n 30 --no-pager" koha-cron-jobs-explained
  elif [ "$hours" -gt 24 ]; then
    khc_result warn cron.recent "No scheduled job has run for $hours hours" "Koha's own cron log (CronjobLog)." \
      "sudo journalctl -u cron -n 30 --no-pager" koha-cron-jobs-explained
  else
    khc_result ok cron.recent "Scheduled jobs ran in the last 24 hours"
  fi
  return 0
}
