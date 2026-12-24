# shellcheck shell=bash
# Stand-in for /usr/share/koha/bin/koha-functions.sh: only the helpers the checks ask.
# Like Koha's own, they go through a helper that reads an optional third argument, which fails under "set -u".
_koha_systemd_unit() { local service=$1 instance=$2 queue=$3; echo "koha-$service$queue@$instance.service"; }
is_plack_running() { _koha_systemd_unit plack "$1" >/dev/null; [ "${STUB_PLACK:-up}" = up ]; }
is_zebra_running() { _koha_systemd_unit zebra "$1" >/dev/null; [ "${STUB_ZEBRA:-up}" = up ]; }
is_indexer_running() { _koha_systemd_unit indexer "$1" >/dev/null; [ "${STUB_INDEXER:-up}" = up ]; }
is_es_indexer_running() { _koha_systemd_unit es_indexer "$1" >/dev/null; [ "${STUB_ES_INDEXER:-up}" = up ]; }
get_worker_queues() { printf '%s\n' default long_tasks; }
is_worker_running() { [[ " ${STUB_WORKER_DOWN:-} " != *" $2 "* ]]; } # STUB_WORKER_DOWN="default long_tasks"
