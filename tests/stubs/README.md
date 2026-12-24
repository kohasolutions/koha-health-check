# Test stand-ins

The unit tests run on a machine without Koha. Each file here stands in for one command the checks call, and
answers what the test asks for through an environment variable, so every verdict (ok, warn, fail) can be produced
on purpose. The live test (`tests/live.sh`, batch B4) runs the same checks against a real Koha instead.

| Stand-in | Controlled by | Default (a healthy server) |
|---|---|---|
| `pgrep` | `STUB_APACHE=up\|down`, `STUB_CRON=up\|down` | up |
| `curl` (Koha pages) | `STUB_HTTP_<port>` (e.g. `STUB_HTTP_8080=500`) or `STUB_HTTP` | 200 |
| `curl` (Elasticsearch) | `STUB_ES` (HTTP code), `STUB_ES_COUNT`, `STUB_ES_ASKED` (text the request must contain) | 200, 1000 |
| `curl` (mail server) | `STUB_SMTP` (curl's exit code), `STUB_SMTP_URL` (the only address that answers) | 0 |
| `yaz-client` | `STUB_ZEBRA_COUNT=<number>\|none` | 1000 |
| `koha-mysql` | `STUB_DB=up\|denied\|down\|hang`, `STUB_SQL_ERROR` (text of a question that fails), `STUB_SQL_LOG` (file that receives the questions) | up |
| `koha-mysql` (answers) | `STUB_DB_VERSION`, `STUB_ENGINE`, `STUB_BIBLIOS`, `STUB_ZEBRAQUEUE`, `STUB_ES_QUEUE`, `STUB_JOBS`, `STUB_CRONLOG`, `STUB_CRON_HOURS`, `STUB_SMTP_ROW`, `STUB_PENDING`, `STUB_FAILED` | 26.0502000, Zebra, 1000 records, nothing waiting or failed |
| `dpkg` | `STUB_DPKG=none` (no package owns the file) | koha-core owns it |
| `df` | `STUB_DISK=<percent>\|none`, `STUB_INODES=<percent>` (both for `/var`) | 50, 5 |
| `journalctl` | `STUB_KERNEL` (the kernel's messages) | nothing |
| `date` | `STUB_MONTH=YY-MM`; the rest is the real date | 26-12 |
| `koha-list` | – | lists `kohadev` |
| `id` | `STUB_UID` | 0 (root), whoever runs the tests |
| `koha-functions.sh` | `STUB_PLACK`, `STUB_ZEBRA`, `STUB_INDEXER`, `STUB_ES_INDEXER` `=up\|down`; `STUB_WORKER_DOWN="default long_tasks"` | all up |
