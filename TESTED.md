# Tested

<!-- Written by `bash tests/live.sh`. Do not edit by hand. -->

The released file ran on a real Koha server, installed from Koha's own packages with one instance and 25 records.
Each problem below was caused on purpose. The tool had to report it, and had to pass again after the repair. "Its own
fix" means that the repair was the command the tool prints.

| | |
|---|---|
| koha-health-check | 1.0.0 |
| Koha | **26.11.00** (package 26.11.00-2) |
| Operating system | Debian GNU/Linux 13 (trixie), with systemd |
| Database | 11.8.9-MariaDB-0+deb13u1 from Debian |
| Search | Zebra and Elasticsearch 8.13.0 |
| Run at | 2026-12-24T06:01:03Z |
| Result | **47 passed, 0 failed** |

| What was checked | Finding | Passed again after |
|---|---|---|
| Apache stopped | `apache.running` ✗ | its own fix |
| Apache module rewrite off | `apache.modules` ✗ | its own fix |
| Plack stopped | `plack.running` ✗ | its own fix |
| Plack switched off | `plack.enabled` ⚠ | its own fix |
| module proxy_http off | `plack.proxy` ✗ | its own fix |
| Plack hangs: connected, but no page | `web.opac` ✗ | repair |
| instance disabled | `instance.enabled` ⚠ | its own fix |
| koha-conf.xml missing | `instance.config` ✗ | repair |
| koha-conf.xml damaged | `instance.config` ✗ | repair |
| Debian 11, whose updates have ended | `system.os` ✗ | repair |
| database stopped | `db.connect` ✗ | its own fix |
| wrong database password | `db.connect` ✗ | repair |
| Koha upgraded, database not | `db.version` ✗ | its own fix |
| database newer than Koha | `db.version` ✗ | repair |
| Zebra stopped | `search.engine` ✗ | its own fix |
| index emptied | `search.index` ✗ | its own fix |
| indexer stopped | `search.indexer` ✗ | its own fix |
| a saved record waits for the index | `search.queue` ⚠ | its own fix |
| one worker stopped | `jobs.worker` ✗ | its own fix |
| a job stuck at New | `jobs.waiting` ⚠ | its own fix |
| cron stopped | `cron.running` ✗ | its own fix |
| schedule file deleted | `cron.files` ✗ | its own fix |
| daily script not executable | `cron.files` ✗ | its own fix |
| no scheduled job has run | `cron.recent` ⚠ | repair |
| sending switched off | `mail.enabled` ⚠ | its own fix |
| mail server stopped | `mail.server` ✗ | repair |
| a notice waits two hours | `mail.pending` ⚠ | its own fix |
| Koha fails to send a notice | `mail.failed` ⚠ | repair |
| a table is gone: the OPAC shows an error page | `web.opac` ✗ | repair |
| the same, seen in the logs | `logs.errors` ⚠ | repair |
| no backup | `backup.recent` ✗ | its own fix |
| backup three days old | `backup.recent` ⚠ | its own fix |
| no index yet | `search.index` ✗ | its own fix |
| Elasticsearch indexer stopped | `search.indexer` ✗ | its own fix |
| wrong Elasticsearch password | `search.engine` ✗ | repair |
| Elasticsearch unreachable | `search.engine` ✗ | repair |

Also checked:

- system.disk is warn: this machine's disk is 92 % used
- every other check passes, exit code 1
- two runs changed no setting, no file of Koha, no row of the database (but for the visitor sessions of the two pages it opens) and no service
- the file also runs from a pipe
- server 1 of 3 is healthy again after all of its repairs
- that notice was then really sent by Koha
- server 2 of 3 is healthy again after all of its repairs
- a disk at 93% is reported
- and no longer once it is gone
- the password is not in the report
- server 3 of 3 is healthy again after all of its repairs

Not covered by this run, only by the unit tests: low memory and processes killed by Linux, an old or a development
version of Koha, recent 502 errors, "MySQL server has gone away", and a server that starts its services without
systemd.

The full log of this run is attached to the release as `test-run-v<version>.txt`.
