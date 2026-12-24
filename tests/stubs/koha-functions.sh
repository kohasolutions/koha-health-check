# shellcheck shell=bash
# Stand-in for /usr/share/koha/bin/koha-functions.sh: only the helpers the checks ask.
is_plack_running() { [ "${STUB_PLACK:-up}" = up ]; }
is_zebra_running() { [ "${STUB_ZEBRA:-up}" = up ]; }
is_indexer_running() { [ "${STUB_INDEXER:-up}" = up ]; }
is_es_indexer_running() { [ "${STUB_ES_INDEXER:-up}" = up ]; }
get_worker_queues() { printf '%s\n' default long_tasks; }
is_worker_running() { [[ " ${STUB_WORKER_DOWN:-} " != *" $2 "* ]]; } # STUB_WORKER_DOWN="default long_tasks"
