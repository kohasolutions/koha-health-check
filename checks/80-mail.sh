# shellcheck shell=bash
# Mail: will a notice that Koha writes reach the reader?
#
#: Mail | `mail.enabled`, `mail.server` | sending is switched off (⚠); Koha's default mail server does not answer (✗). It is only greeted: no message, no login | [SMTP](koha-smtp-configuration)
#: Mail | `mail.pending`, `mail.failed` | e-mail or SMS notices waited over an hour, or failed in the last 7 days (⚠) | [SMTP](koha-smtp-configuration)
#
# A notice passes three gates, and each is checked: sending is switched on for the instance (koha-email-enable), the
# mail server answers, and the queue moves. No message is sent and nobody logs in: the mail server is only greeted.
#
# The mail server is found by Koha's own rule (Koha::SMTP::Servers::get_default): the default in the database, else
# <smtp_server> in koha-conf.xml, else localhost:25. A server set for one library only is not checked.

khc_register instance check_mail_enabled
khc_register instance check_mail_server
khc_register instance check_mail_queue

check_mail_enabled() {
  if [ -e "$KHC_VARLIB/$1/email.enabled" ]; then
    khc_result ok mail.enabled "Sending notices is switched on"
  else
    khc_result warn mail.enabled "Sending notices is switched off: they are written but never sent" \
      "No file $KHC_VARLIB/$1/email.enabled" "sudo koha-email-enable $1" koha-smtp-configuration
  fi
  return 0
}

check_mail_server() {
  local inst=$1 host port ssl scheme=smtp rc
  command -v koha-mysql >/dev/null 2>&1 || return 0
  khc_query "$inst" mail.server "which mail server is used" \
    "SELECT host, port, ssl_mode FROM smtp_servers WHERE is_default = 1 LIMIT 1" || return 0
  if [ -n "$KHC_ANSWER" ]; then
    IFS=$'\t' read -r host port ssl <<<"$KHC_ANSWER"
  else
    host=$(khc_conf "$inst" config/smtp_server/host)
    port=$(khc_conf "$inst" config/smtp_server/port)
    ssl=$(khc_conf "$inst" config/smtp_server/ssl_mode)
  fi
  host=${host:-localhost} port=${port:-25}
  [ "$ssl" = ssl ] && scheme=smtps
  khc_run curl -sk -o /dev/null --max-time 10 "$scheme://$host:$port" >/dev/null 2>&1
  rc=$?
  case $rc in
    # curl: 5/6 name not found, 7 refused, 28 its time limit, 35 no TLS there; 124 is our own limit.
    5 | 6 | 7 | 28 | 35 | 124)
      local why="nothing answers there"
      case $rc in
        5 | 6) why="the name is not known" ;;
        28 | 124) why="no answer in time; many hosts block outgoing port 25" ;;
        35) why="it does not speak SSL on this port" ;;
      esac
      khc_result fail mail.server "The mail server does not answer, so no notice can be sent" "$host:$port: $why" \
        "curl -v $scheme://$host:$port    # then correct it in Administration > SMTP servers" koha-smtp-configuration ;;
    *) khc_result ok mail.server "The mail server answers" "$host:$port" ;;
  esac
  return 0
}

check_mail_queue() {
  local inst=$1 n since
  command -v koha-mysql >/dev/null 2>&1 || return 0
  # Only e-mail and SMS leave through the 15-minute job; print notices wait for a person, which is normal.
  # With sending switched off every notice waits: mail.enabled already said why.
  if [ -e "$KHC_VARLIB/$inst/email.enabled" ] &&
    khc_query "$inst" mail.pending "whether notices are waiting" \
      "SELECT COUNT(*), MIN(time_queued) FROM message_queue WHERE status = 'pending'
       AND message_transport_type IN ('email', 'sms') AND time_queued < '$(khc_ago "$inst" '1 hour')'"; then
    IFS=$'\t' read -r n since <<<"$KHC_ANSWER"
    if [ "$n" = 0 ]; then
      khc_result ok mail.pending "No notice has waited over an hour"
    else
      khc_result warn mail.pending "$n notice(s) have waited over an hour to be sent; Koha sends every 15 minutes" \
        "Oldest: $since" \
        "sudo koha-foreach --chdir --enabled --email /usr/share/koha/bin/cronjobs/process_message_queue.pl -v    # sends them now" \
        koha-smtp-configuration
    fi
  fi

  # NO_EMAIL (the reader has no address) is about the reader's record, not about mail, and is not counted.
  khc_query "$inst" mail.failed "whether notices failed" \
    "SELECT COALESCE(NULLIF(SUBSTRING_INDEX(failure_code, ':', 1), ''), 'no reason recorded') AS reason, COUNT(*)
     FROM message_queue WHERE status = 'failed' AND message_transport_type IN ('email', 'sms')
     AND COALESCE(failure_code, '') <> 'NO_EMAIL' AND updated_on > NOW() - INTERVAL 7 DAY
     GROUP BY reason ORDER BY COUNT(*) DESC, reason" || return 0
  if [ -z "$KHC_ANSWER" ]; then
    khc_result ok mail.failed "No notice failed to send in the last 7 days"
  else
    khc_result warn mail.failed "Notices failed to send in the last 7 days" \
      "$(awk -F'\t' '{ printf "%s: %s\n", $1, $2 }' <<<"$KHC_ANSWER")" \
      "sudo koha-mysql $inst -e \"SELECT message_id, to_address, failure_code, updated_on FROM message_queue WHERE status = 'failed' ORDER BY updated_on DESC LIMIT 10\"    # SENDMAIL: the mail server refused it" \
      koha-smtp-configuration
  fi
  return 0
}
