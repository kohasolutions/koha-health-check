# shellcheck shell=bash
# Plack: Koha's fast mode. When it is switched on in Apache but not running, every page is a 502 Proxy Error.
#
#: Plack | `plack.enabled`, `plack.running`, `plack.proxy` | Plack is off (⚠); on but not running (✗, every page is a 502); `proxy_http` is off | [Plack 502](koha-plack-502-error)
#: Plack | `plack.recent_502` | Apache logged that it could not reach Plack | [Plack 502](koha-plack-502-error)
#
# "Enabled" is read from the instance's Apache file (the same Include lines Koha's is_plack_enabled looks for).
# "Running" is asked of Koha's own is_plack_running, which knows whether this server uses systemd or SysV.

khc_register instance check_plack

khc_plack_enabled() {
  grep -Eq '^[[:space:]]*Include /etc/koha/apache-shared-(opac|intranet)-plack.conf' "$1"
}

check_plack() {
  local inst=$1 site
  site=$(khc_apache_site "$inst") || return 0
  if ! khc_plack_enabled "$site"; then
    khc_result warn plack.enabled "Plack is off: every page is slower than it needs to be" "" \
      "sudo koha-plack --enable $inst && sudo koha-plack --start $inst && sudo systemctl restart apache2" \
      koha-plack-502-error
    return 0
  fi
  if ! declare -F is_plack_running >/dev/null; then
    return 0 # koha.installed already failed: there is no Koha helper to ask
  fi
  if khc_koha is_plack_running "$inst" >/dev/null; then
    khc_result ok plack.running "Plack is on and running"
  else
    khc_result fail plack.running "Plack is on in Apache but not running: pages show 502 Proxy Error" "" \
      $'sudo koha-plack --start '"$inst"$'\nsudo tail -n 30 '"$KHC_LOGS/$inst"'/plack-error.log    # if it stops again: why' \
      koha-plack-502-error
    return 0
  fi
  if [ ! -e "$KHC_APACHE/mods-enabled/proxy_http.load" ]; then
    khc_result fail plack.proxy "Apache cannot pass pages to Plack: module proxy_http is off" "" \
      "sudo a2enmod proxy_http && sudo systemctl restart apache2" koha-plack-502-error
  fi
  # Apache's words when Plack refused or dropped a request (AH01114 / AH00957: connect failed; AH01102: no answer).
  local hits
  hits=$(khc_log_grep "$inst" 'AH01114|AH00957|AH01102' 2000 opac-error.log intranet-error.log)
  if [ -n "$hits" ]; then
    khc_result warn plack.recent_502 \
      "Apache could not reach Plack $(wc -l <<<"$hits" | tr -d ' ') time(s) recently (502 errors)" \
      "Last: $(tail -n 1 <<<"$hits" | cut -c1-200)" \
      "sudo tail -n 50 $KHC_LOGS/$inst/plack-error.log    # what Plack was doing then" koha-plack-502-error
  fi
  return 0
}
