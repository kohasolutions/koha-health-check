# shellcheck shell=bash
# Search: is the search engine up, does its index hold the catalogue, and do new records reach it?
#
#: Search | `search.engine` | Zebra is not running; Elasticsearch does not answer, or refuses the login. Only the engine Koha uses is checked | [Zebra](koha-rebuild-zebra-index), [Elasticsearch](koha-elasticsearch-setup)
#: Search | `search.index` | the index is empty or missing (✗), or holds under 90 % of the catalogue (⚠) | [Zebra](koha-rebuild-zebra-index), [Elasticsearch](koha-elasticsearch-setup)
#: Search | `search.indexer`, `search.queue` | the indexer is not running (✗); records have waited over an hour to be indexed (⚠) | [Zebra](koha-rebuild-zebra-index), [Elasticsearch](koha-elasticsearch-setup)
#
# Koha searches with Zebra or Elasticsearch (system preference SearchEngine); only the one in use is checked.
#   engine   Zebra: Koha's own is_zebra_running. Elasticsearch: a node from koha-conf.xml answers.
#   index    the engine is asked how many bibliographic records it holds, and that is compared with the database.
#            Looking for index files would miss an index that is there but empty or half built.
#   indexer  the daemon that carries each saved record into the index, and the queue it works through.

khc_register instance check_search

# An index holding less than this share of the catalogue (percent) is reported. Not 100: a few records with broken
# MARC never reach the index on many healthy servers.
KHC_INDEX_MIN=90

check_search() {
  local inst=$1 engine records
  command -v koha-mysql >/dev/null 2>&1 || return 0 # koha.installed already failed
  khc_query "$inst" search.engine "which search engine is used" \
    "SELECT value FROM systempreferences WHERE variable='SearchEngine'" || return 0
  engine=${KHC_ANSWER:-Zebra}
  khc_query "$inst" search.index "how many records the catalogue has" "SELECT COUNT(*) FROM biblio" || return 0
  records=$KHC_ANSWER
  case $engine in
    Elasticsearch) khc_check_elasticsearch "$inst" "$records" ;;
    *) khc_check_zebra "$inst" "$records" ;;
  esac
  return 0
}

# ── Zebra ────────────────────────────────────────────────────────────────────────────────────────────────────────

khc_check_zebra() { # instance records-in-the-database
  local inst=$1 records=$2 indexed
  declare -F is_zebra_running >/dev/null || return 0 # koha.installed already failed
  if khc_koha is_zebra_running "$inst" >/dev/null; then
    khc_result ok search.engine "Zebra, the search engine, is running"
    indexed=$(khc_zebra_count "$inst")
    khc_index_verdict "$indexed" "$records" "sudo koha-rebuild-zebra -f -v $inst" koha-rebuild-zebra-index
  else
    khc_result fail search.engine "Zebra, the search engine, is not running: searches find nothing" "" \
      "sudo koha-zebra --start $inst"$'\n'"sudo tail -n 30 $KHC_LOGS/$inst/zebra-error.log    # if it stops again: why" \
      koha-rebuild-zebra-index
  fi

  # A server may index from cron instead of the daemon (USE_INDEXER_DAEMON="no"); then only the queue can tell.
  if ! grep -Eqs '^[[:space:]]*USE_INDEXER_DAEMON="?no' "$KHC_ETC/default/koha-common" &&
    declare -F is_indexer_running >/dev/null; then
    if khc_koha is_indexer_running "$inst" >/dev/null; then
      khc_result ok search.indexer "The Zebra indexer is running"
    else
      khc_result fail search.indexer "The Zebra indexer is not running: new and edited records are not found" "" \
        "sudo koha-indexer --start $inst" koha-rebuild-zebra-index
    fi
  fi
  khc_check_index_queue "$inst" "SELECT COUNT(*), MIN(time) FROM zebraqueue
    WHERE done = 0 AND time < NOW() - INTERVAL 1 HOUR" \
    "sudo koha-indexer --restart $inst" koha-rebuild-zebra-index
}

# How many bibliographic records Zebra holds; prints nothing when it did not answer. The commands go in on
# stdin, not as arguments, so the password is never visible in the process list.
khc_zebra_count() {
  local inst=$1 socket user pass base
  socket=$(khc_conf "$inst" 'listen[@id="biblioserver"]')
  user=$(khc_conf "$inst" 'serverinfo[@id="biblioserver"]/user')
  pass=$(khc_conf "$inst" 'serverinfo[@id="biblioserver"]/password')
  base=$(khc_conf "$inst" config/biblioserver)
  printf '%s\n' "auth $user/$pass" "open $socket" "base ${base:-biblios}" \
    'find @attr 1=_ALLRECORDS @attr 2=103 ""' quit |
    khc_run yaz-client 2>/dev/null | sed -nE 's/^Number of hits: ([0-9]+).*/\1/p' | head -n 1
}

# ── Elasticsearch ────────────────────────────────────────────────────────────────────────────────────────────────

khc_check_elasticsearch() { # instance records-in-the-database
  local inst=$1 records=$2 index node reply='' code=000 nodes tried='' rebuild="sudo koha-elasticsearch --rebuild -d -v $1"
  nodes=$(khc_conf "$inst" config/elasticsearch/server)
  index=$(khc_conf "$inst" config/elasticsearch/index_name)
  if [ -z "$nodes" ] || [ -z "$index" ]; then
    khc_result fail search.engine "Koha is set to Elasticsearch, but koha-conf.xml does not say where it is" \
      "No <server> or <index_name> inside <elasticsearch>." \
      "sudo nano $KHC_SITES/$inst/koha-conf.xml    # add the <elasticsearch> block" koha-elasticsearch-setup
    return 0
  fi
  while IFS= read -r node; do # a cluster lists several; one that answers is enough
    tried+=" ${node##*@}" # without the login a URL may carry
    reply=$(khc_es_get "$inst" "$node" "${index}_biblios/_count")
    code=${reply##*$'\n'}
    [ "${code:-000}" != 000 ] && break
  done <<<"$nodes"

  case $code in
    200)
      khc_result ok search.engine "Elasticsearch, the search engine, answers"
      khc_index_verdict "$(sed -nE 's/.*"count"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' <<<"$reply" | head -n 1)" \
        "$records" "$rebuild" koha-elasticsearch-setup ;;
    404)
      khc_result ok search.engine "Elasticsearch, the search engine, answers"
      khc_result fail search.index "Elasticsearch has no index for this catalogue: searches find nothing" \
        "Index ${index}_biblios does not exist." "$rebuild" koha-elasticsearch-setup ;;
    401 | 403)
      khc_result fail search.engine "Elasticsearch refuses Koha's user name or password" "HTTP $code from ${node##*@}" \
        "sudo nano $KHC_SITES/$inst/koha-conf.xml    # correct <userinfo> inside <elasticsearch>" \
        koha-elasticsearch-setup ;;
    '' | 000)
      khc_result fail search.engine "Elasticsearch, the search engine, does not answer: searches fail" \
        "Tried:$tried" \
        "sudo systemctl status elasticsearch --no-pager    # on the server that runs it" koha-elasticsearch-setup ;;
    *)
      khc_result fail search.engine "Elasticsearch, the search engine, answers with an error (HTTP $code)" \
        "$(head -n 1 <<<"$reply" | cut -c1-200)" \
        "sudo journalctl -u elasticsearch -n 30 --no-pager" koha-elasticsearch-setup ;;
  esac

  if declare -F is_es_indexer_running >/dev/null; then # older Koha has no such daemon
    if khc_koha is_es_indexer_running "$inst" >/dev/null; then
      khc_result ok search.indexer "The Elasticsearch indexer is running"
    else
      khc_result fail search.indexer "The Elasticsearch indexer is not running: new and edited records are not found" "" \
        "sudo koha-es-indexer --start $inst" koha-elasticsearch-setup
    fi
  fi
  khc_check_index_queue "$inst" "SELECT COUNT(*), MIN(enqueued_on) FROM background_jobs
    WHERE status = 'new' AND queue = 'elastic_index' AND enqueued_on < '$(khc_ago "$inst" '1 hour')'" \
    "sudo koha-es-indexer --restart $inst" koha-elasticsearch-setup
}

# GET a path from one node: the body, then the HTTP code on a line of its own. The login goes in on stdin (-K -),
# so it is never visible in the process list.
khc_es_get() { # instance node path
  local inst=$1 node=$2 path=$3 login scheme=http
  [ "$(khc_conf "$inst" config/elasticsearch/use_https)" = 1 ] && scheme=https
  case $node in *://*) ;; *) node=$scheme://$node ;; esac
  login=$(khc_conf "$inst" config/elasticsearch/userinfo)
  login=${login//\\/\\\\} login=${login//\"/\\\"}
  {
    [ -n "$login" ] && printf 'user = "%s"\n' "$login"
    printf 'url = "%s"\n' "${node%/}/$path"
  } | khc_run curl -sk --max-time 10 -w '\n%{http_code}' -K - 2>/dev/null
}

# ── Both engines ─────────────────────────────────────────────────────────────────────────────────────────────────

khc_index_verdict() { # indexed records rebuild-command kb
  local indexed=$1 records=$2 fix=$3 kb=$4
  if ! [[ $indexed =~ ^[0-9]+$ ]]; then
    khc_result warn search.index "The search engine did not say how many records it holds" \
      "The catalogue has $records." "$fix    # if searches find nothing" "$kb"
  elif [ "$records" -gt 0 ] && [ "$indexed" = 0 ]; then
    khc_result fail search.index "The search index is empty: searches find nothing" \
      "0 of $records records are indexed." "$fix" "$kb"
  elif [ $((indexed * 100)) -lt $((records * KHC_INDEX_MIN)) ]; then
    khc_result warn search.index "Part of the catalogue is missing from the search index" \
      "$indexed of $records records are indexed." "$fix" "$kb"
  else
    khc_result ok search.index "The search index holds the catalogue" "$indexed indexed, $records in the database"
  fi
}

khc_check_index_queue() { # instance sql fix kb; the SQL returns: how many wait over an hour, since when
  local n since
  khc_query "$1" search.queue "whether records wait to be indexed" "$2" || return 0
  IFS=$'\t' read -r n since <<<"$KHC_ANSWER"
  if [ "$n" = 0 ]; then
    khc_result ok search.queue "No record is waiting to be indexed"
  else
    khc_result warn search.queue "$n change(s) have waited over an hour to reach the search index" \
      "Oldest: $since" "$3" "$4"
  fi
}
