# shellcheck shell=bash
# Stand-in for /usr/share/koha/bin/koha-functions.sh: only the helpers the checks ask.
is_plack_running() { [ "${STUB_PLACK:-up}" = up ]; }
