# shellcheck shell=bash
# Web: is Apache running with the modules Koha needs, and do the instance's OPAC and staff sites answer?
#
#: Web | `apache.running` | Apache is not running | [Apache ports](koha-apache-ports-8080)
#: Web | `apache.modules` | `rewrite`, `headers` or `cgi` is off | [RewriteEngine error](koha-apache-rewriteengine-error)
#: Web | `web.opac`, `web.staff` | the OPAC or staff site does not answer (✗), takes over 10 seconds (✗), shows a 5xx error (✗), or another code (⚠). Ports and host names are read from the instance's Apache file | [500 error](koha-internal-server-error-500)
#
# The sites are found by reading the instance's own Apache file (every <VirtualHost> and the ServerName in it),
# not by assuming ports 80 and 8080: many servers move them. Each site is then asked for its main page on
# 127.0.0.1 with the right Host header, so the answer does not depend on DNS or on the firewall.

khc_register server check_apache_running
khc_register server check_apache_modules
khc_register instance check_sites_answer

check_apache_running() {
  if pgrep -x apache2 >/dev/null 2>&1 || pgrep -x httpd >/dev/null 2>&1; then
    khc_result ok apache.running "Apache is running"
  else
    khc_result fail apache.running "Apache is not running, so no Koha page can be opened" "" \
      $'sudo systemctl start apache2\nsudo journalctl -u apache2 -n 30 --no-pager    # if it does not start: why' \
      koha-apache-ports-8080
  fi
  return 0
}

check_apache_modules() {
  local missing=() m
  # rewrite: Koha's URLs; headers: Koha's security headers; cgi or cgid: every page without Plack.
  for m in rewrite headers; do
    [ -e "$KHC_APACHE/mods-enabled/$m.load" ] || missing+=("$m")
  done
  [ -e "$KHC_APACHE/mods-enabled/cgi.load" ] || [ -e "$KHC_APACHE/mods-enabled/cgid.load" ] || missing+=(cgi)
  if [ ${#missing[@]} = 0 ]; then
    khc_result ok apache.modules "Apache modules Koha needs are on" "rewrite, headers, cgi"
  else
    khc_result fail apache.modules "Apache modules Koha needs are off: ${missing[*]}" \
      "Not in $KHC_APACHE/mods-enabled/" "sudo a2enmod ${missing[*]} && sudo systemctl restart apache2" \
      koha-apache-rewriteengine-error
  fi
  return 0
}

# Prints one line per <VirtualHost>: "kind port scheme servername", kind = opac | staff | other.
khc_vhosts() {
  awk '
    /^[[:space:]]*<VirtualHost/ { inv=1; kind="other"; name=""; scheme="http"
      addr=$2; sub(/>.*/, "", addr); port=addr; sub(/.*:/, "", port); if (port == addr) port=80; next }
    inv && /^[[:space:]]*ServerName[[:space:]]/ { name=$2 }
    inv && /^[[:space:]]*Include[[:space:]].*apache-shared-opac/ { kind="opac" }
    inv && /^[[:space:]]*Include[[:space:]].*apache-shared-intranet/ { kind="staff" }
    inv && /^[[:space:]]*SSLEngine[[:space:]]+[Oo]n/ { scheme="https" }
    /^[[:space:]]*<\/VirtualHost>/ { if (inv) print kind, port, scheme, (name == "" ? "localhost" : name); inv=0 }
  ' "$1"
}

check_sites_answer() {
  local inst=$1 site kind port scheme name code path label curl_exit
  site=$(khc_apache_site "$inst") || return 0 # instance.apache_site already reported it
  while read -r kind port scheme name; do
    case $kind in
      opac) label="OPAC" path=/cgi-bin/koha/opac-main.pl ;;
      staff) label="Staff interface" path=/cgi-bin/koha/mainpage.pl ;;
      *) continue ;;
    esac
    code=$(khc_run curl -sk -o /dev/null -w '%{http_code}' --max-time 10 \
      --resolve "$name:$port:127.0.0.1" "$scheme://$name:$port$path" 2>/dev/null)
    curl_exit=$?
    code=${code:-000}
    # curl 28 (124 from khc_run): connected, but no page in time. Not a closed port, so not the advice for one.
    [[ $curl_exit == 28 || $curl_exit == 124 ]] && code=slow
    case $code in
      2?? | 3??)
        khc_result ok "web.$kind" "$label answers" "$scheme://$name:$port → $code" ;;
      slow)
        khc_result fail "web.$kind" "$label takes over 10 seconds to show a page" \
          "No page from $scheme://$name:$port$path in 10 seconds. Normal only in the first minute after a restart: then run this again." \
          $'uptime    # the load; far above the number of processors means the server is overloaded\n'"sudo tail -n 30 $KHC_LOGS/$inst/plack-error.log" ;;
      000)
        khc_result fail "web.$kind" "$label does not answer on port $port" \
          "Nothing answered $scheme://$name:$port$path on this server." \
          $'sudo ss -ltnp | grep apache2    # which ports Apache listens on\ngrep -n Listen /etc/apache2/ports.conf' \
          koha-apache-ports-8080 ;;
      5??)
        khc_result fail "web.$kind" "$label shows an error page (HTTP $code)" \
          "$scheme://$name:$port$path answered $code." \
          "sudo tail -n 30 $KHC_LOGS/$inst/plack-error.log $KHC_LOGS/$inst/$([ "$kind" = opac ] && echo opac || echo intranet)-error.log" \
          koha-internal-server-error-500 ;;
      *)
        khc_result warn "web.$kind" "$label answers HTTP $code instead of the page" \
          "$scheme://$name:$port$path answered $code." "" koha-apache-ports-8080 ;;
    esac
  done < <(khc_vhosts "$site")
  return 0
}
