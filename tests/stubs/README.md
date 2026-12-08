# Test stand-ins

The unit tests run on a machine without Koha. Each file here stands in for one command the checks call, and
answers what the test asks for through an environment variable, so every verdict (ok, warn, fail) can be produced
on purpose. The live test (`tests/live.sh`, batch B4) runs the same checks against a real Koha instead.

| Stand-in | Controlled by | Default (a healthy server) |
|---|---|---|
| `pgrep` | `STUB_APACHE=up\|down` | up |
| `curl` | `STUB_HTTP_<port>` (e.g. `STUB_HTTP_8080=500`) or `STUB_HTTP` | 200 |
| `koha-mysql` | `STUB_DB=up\|denied\|down\|hang`, `STUB_DB_VERSION` | up, 26.0502000 |
| `koha-list` | – | lists `kohadev` |
| `id` | `STUB_UID` | 0 (root), whoever runs the tests |
| `koha-functions.sh` | `STUB_PLACK=up\|down` | up |
