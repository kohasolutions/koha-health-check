# koha-health-check

Diagnose a Koha server in one command. It checks Apache, Plack, the database, search, background jobs, cron, mail,
error logs, disks, memory, versions and backups, for each Koha instance. For every problem it finds it prints the cause, the command that fixes it, and an article
that explains it. It is read-only: it never changes anything on the server.

[![Checks](https://github.com/kohasolutions/koha-health-check/actions/workflows/ci.yml/badge.svg)](https://github.com/kohasolutions/koha-health-check/actions/workflows/ci.yml)
[![MIT licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

## Who this is for

- Anyone who runs Koha from the Debian/Ubuntu packages (`koha-common`) and wants to know quickly what is wrong when
  the OPAC or staff interface shows an error, or wants a check that cron or a monitoring system can run.
- You need root (`sudo`) on the Koha server. Nothing to install: it uses `bash`, `curl`, `xmlstarlet`,
  `koha-mysql` and `yaz-client`, which a Koha server already has.

## Quick start

On the Koha server:

```bash
curl -fsSLO https://github.com/kohasolutions/koha-health-check/releases/latest/download/koha-health-check.sh
less koha-health-check.sh     # it will run as root, so have a look first
sudo bash koha-health-check.sh
```

It is one file, and nothing is installed. Each line is one check: ✓ passed, ⚠ a warning, ✗ a failure. Under every
⚠ and ✗ come the evidence, the command to fix it (`Fix:`) and the article that explains it (`Read:`).

A real report, from the live test, with one background worker stopped on purpose:

<!-- report:start -->
```text
koha-health-check 1.0.0 · koha-server · 2026-12-24T05:03:49Z

Server
  ✓ Koha is installed (1 instance)
  ✓ Apache is running
  ✓ Apache modules Koha needs are on (rewrite, headers, cgi)
  ⚠ A disk is nearly full
      /: 93 % of its space used
      Fix:  sudo du -xh --max-depth=3 / | sort -h | tail -n 15    # what takes the room
  ✓ There is free memory (11 % available)
  ✓ The operating system gets security updates (Debian GNU/Linux 13 (trixie), until 2030-06-30)
  ✓ Cron, which starts Koha's scheduled jobs, is running
  ✓ Koha's schedule is installed (cron.d, hourly, daily)

Instance library
  ✓ koha-conf.xml is present and valid
  ✓ Instance is enabled
  ✓ OPAC answers (http://library.example.org:80 → 200)
  ✓ Staff interface answers (http://library-intra.example.org:8080 → 200)
  ✓ Koha is a recent release (26.11.00.001)
  ✓ Plack is on and running
  ✓ Database answers (11.8.9-MariaDB-0+deb13u1 from Debian)
  ✓ Database is up to date with Koha 26.11.00.001
  ✓ Zebra, the search engine, is running
  ✓ The search index holds the catalogue (25 indexed, 25 in the database)
  ✓ The Zebra indexer is running
  ✓ No record is waiting to be indexed
  ✗ A background job worker is not running: its jobs stay at "New"
      Not running for: long_tasks
      Fix:  sudo koha-worker --all-queues --restart library
      Fix:  sudo tail -n 30 /var/log/koha/library/worker-error.log    # if it stops again: why
      Read: https://kohasolutions.com/knowledge-base/koha-background-jobs-stuck-new
  ✓ No background job has waited over an hour
  ✓ Sending notices is switched on
  ✓ The mail server answers (localhost:25)
  ✓ No notice has waited over an hour
  ✓ No notice failed to send in the last 7 days
  ⚠ Koha logged 1 kind(s) of serious error in the last 24 hours
      1x Uncaught exception processing job id=N: Exception 'Koha::Exceptions::BackgroundJob::StepOutOfBounds' thrown 'Cannot move progress forward'
      Fix:  sudo tail -n 50 /var/log/koha/library/worker-error.log
      Read: https://kohasolutions.com/knowledge-base/koha-internal-server-error-500
  ✓ There is a recent backup of the database (0 hours old)

25 passed, 2 warnings, 1 failure
```
<!-- report:end -->

## Usage

```bash
sudo bash koha-health-check.sh                 # every instance on this server
sudo bash koha-health-check.sh mylibrary       # one instance (name several to check several)
sudo bash koha-health-check.sh --json          # one JSON object, for monitoring
```

**Exit code:** `0` everything passed · `1` warnings only · `2` at least one failure · `3` the command was used wrongly.
So a cron line or a monitoring system can act on the result without reading it.

## Options

| Option | Does |
|---|---|
| `--json` | print one JSON object: `summary` (`ok`, `warn`, `fail`) and `results[]` (`id`, `scope`, `status`, `title`, `detail`, `fix`, `kb`) |
| `--ascii` | `OK` / `WARN` / `FAIL` instead of ✓ ⚠ ✗ (automatic when the terminal is not UTF-8) |
| `--no-colour` | no colours (also when `NO_COLOR` is set, or the output is not a terminal) |
| `--version`, `-h` | version, help |

Each finding has a stable `id` such as `plack.running`, so a monitoring rule can watch one check.

## What it checks

<!-- checks:start -->
| Area | Check (`id`) | ✗ / ⚠ when | Article |
|---|---|---|---|
| Koha | `koha.installed`, `koha.instances` | Koha's commands are missing; no instance exists |  |
| Instance | `instance.config` | `koha-conf.xml` missing, unreadable or not valid XML | [koha-conf.xml not found](https://kohasolutions.com/knowledge-base/koha-conf-xml-not-found) |
| Instance | `instance.enabled`, `instance.apache_site` | the instance is disabled (`koha-disable`); it has no Apache site |  |
| Web | `apache.running` | Apache is not running | [Apache ports](https://kohasolutions.com/knowledge-base/koha-apache-ports-8080) |
| Web | `apache.modules` | `rewrite`, `headers` or `cgi` is off | [RewriteEngine error](https://kohasolutions.com/knowledge-base/koha-apache-rewriteengine-error) |
| Web | `web.opac`, `web.staff` | the OPAC or staff site does not answer (✗), shows a 5xx error (✗), or another code (⚠). Ports and host names are read from the instance's Apache file | [500 error](https://kohasolutions.com/knowledge-base/koha-internal-server-error-500) |
| System | `system.disk` | a disk Koha uses is 97 % full or out of inodes (✗), or 90 % full (⚠) |  |
| System | `system.memory` | under 10 % of memory is free, or Linux killed a process for lack of memory in the last 7 days (⚠) |  |
| System | `system.os` | the Debian or Ubuntu release no longer gets free security updates (✗), or will stop within 90 days (⚠) | [Which Ubuntu or Debian](https://kohasolutions.com/knowledge-base/koha-supported-ubuntu-debian-versions) |
| Koha | `koha.version` | this Koha is over two years old, or is a development version (⚠) | [Upgrade Koha](https://kohasolutions.com/knowledge-base/koha-upgrade-step-by-step) |
| Plack | `plack.enabled`, `plack.running`, `plack.proxy` | Plack is off (⚠); on but not running (✗, every page is a 502); `proxy_http` is off | [Plack 502](https://kohasolutions.com/knowledge-base/koha-plack-502-error) |
| Plack | `plack.recent_502` | Apache logged that it could not reach Plack | [Plack 502](https://kohasolutions.com/knowledge-base/koha-plack-502-error) |
| Database | `db.connect` | Koha cannot log in, or the database server cannot be reached | [Access denied](https://kohasolutions.com/knowledge-base/koha-database-access-denied) |
| Database | `db.version` | Koha was upgraded but the database was not (or the reverse) | [Update loop](https://kohasolutions.com/knowledge-base/koha-database-update-loop) |
| Database | `db.gone_away` | "MySQL server has gone away" in the logs |  |
| Search | `search.engine` | Zebra is not running; Elasticsearch does not answer, or refuses the login. Only the engine Koha uses is checked | [Zebra](https://kohasolutions.com/knowledge-base/koha-rebuild-zebra-index), [Elasticsearch](https://kohasolutions.com/knowledge-base/koha-elasticsearch-setup) |
| Search | `search.index` | the index is empty or missing (✗), or holds under 90 % of the catalogue (⚠) | [Zebra](https://kohasolutions.com/knowledge-base/koha-rebuild-zebra-index), [Elasticsearch](https://kohasolutions.com/knowledge-base/koha-elasticsearch-setup) |
| Search | `search.indexer`, `search.queue` | the indexer is not running (✗); records have waited over an hour to be indexed (⚠) | [Zebra](https://kohasolutions.com/knowledge-base/koha-rebuild-zebra-index), [Elasticsearch](https://kohasolutions.com/knowledge-base/koha-elasticsearch-setup) |
| Jobs | `jobs.worker`, `jobs.waiting` | a worker is not running (✗); jobs have been at "New" for over an hour (⚠) | [Jobs stuck at New](https://kohasolutions.com/knowledge-base/koha-background-jobs-stuck-new) |
| Cron | `cron.running`, `cron.files` | cron is not running; Koha's schedule is missing, or not executable, which cron skips silently | [Cron jobs](https://kohasolutions.com/knowledge-base/koha-cron-jobs-explained) |
| Cron | `cron.recent` | no scheduled job ran in the last 24 hours (⚠). Only when the system preference `CronjobLog` is on | [Cron jobs](https://kohasolutions.com/knowledge-base/koha-cron-jobs-explained) |
| Mail | `mail.enabled`, `mail.server` | sending is switched off (⚠); Koha's default mail server does not answer (✗). It is only greeted: no message, no login | [SMTP](https://kohasolutions.com/knowledge-base/koha-smtp-configuration) |
| Mail | `mail.pending`, `mail.failed` | e-mail or SMS notices waited over an hour, or failed in the last 7 days (⚠) | [SMTP](https://kohasolutions.com/knowledge-base/koha-smtp-configuration) |
| Errors | `logs.errors` | serious errors in the instance's logs in the last 24 hours, the same ones grouped and counted (⚠) | [500 error](https://kohasolutions.com/knowledge-base/koha-internal-server-error-500) |
| Backups | `backup.recent` | no database backup on this server, the newest is over 7 days old or empty (✗); over 2 days old (⚠) | [Backup and restore](https://kohasolutions.com/knowledge-base/koha-backup-and-restore-koha-dump) |
| Tool | `server.root` | the tool is not run as root, so some files cannot be read (⚠) |  |
| Tool | `instance.exists` | the instance named on the command line does not exist |  |
<!-- checks:end -->

The table is generated from the check files (`node tools/checks-table.mjs`), so it lists exactly what the code does.

## How it works

The tool asks Koha the way Koha asks itself: whether Plack is running comes from Koha's own `koha-functions.sh`
(so systemd and SysV servers are both right), the database is reached with `koha-mysql`, and "update pending" uses
Koha's own version rule. Every command has a time limit, so a hung database cannot hang the report. The full design,
and how to add a check, is in [docs/DESIGN.md](docs/DESIGN.md).

## Security

- **Read-only.** It reads configuration and log files, sends `SELECT` statements and asks `127.0.0.1` for two pages
  (Koha notes a visitor session for each, as for any visitor).
  It never starts, stops, writes or repairs anything; fixes are printed for you to run. A unit test proves the
  fixture server is byte-for-byte the same after a run.
- It stores nothing and sends nothing off the server. Passwords from `koha-conf.xml` are never printed.

## Testing

Every check was tried on a real Koha server: the problem was caused on purpose, the tool had to report it, and it had
to pass again after the repair, which was the command the tool itself prints wherever a command can do it.
[TESTED.md](TESTED.md) lists each one, with the Koha version, the system and the date, and what was not covered. The
full log is attached to the [release](https://github.com/kohasolutions/koha-health-check/releases/latest).

```bash
make lint          # shellcheck on every script
make test-unit     # the unit tests, several at once, in a throwaway container
make test-live     # the live test: builds a Koha server in Docker, breaks it, writes TESTED.md
```

The unit tests start from a healthy fixture server, break one thing per test, and check the exact finding, fix and
article (`tests/unit.bats`). Deliberate bugs put into the checks while writing them were each caught by a test.

## Contributing

Issues and pull requests are welcome; see [CONTRIBUTING.md](https://github.com/kohasolutions/.github/blob/main/CONTRIBUTING.md).
A new check is one function in `checks/` plus its tests ([docs/DESIGN.md §7](docs/DESIGN.md#7-adding-a-check)).

## Related

- [koha-backup](https://github.com/kohasolutions/koha-backup): scheduled `koha-dump` backups with a monthly restore test
- [koha-sql-reports](https://github.com/kohasolutions/koha-sql-reports): SQL reports that work on current Koha
- Knowledge base: [Koha troubleshooting articles](https://kohasolutions.com/knowledge-base)

## About Koha Solutions

<!-- about:start -->
## About Koha Solutions

**Koha Solutions** helps libraries run Koha well: Koha hosting, migration and support for libraries worldwide.
Our mission: empowering libraries with smart digital solutions.

We work with college, university, school and public libraries, entirely online. What we do:

- **Koha Cloud** ([myopac.com](https://myopac.com)): Koha's library workflows as a fully managed service. We set it
  up, host it, back it up and upgrade it, so the library can look after its readers instead of a server.
- **Koha Certificate** ([kohasolutions.com/koha-certificate](https://kohasolutions.com/koha-certificate)): Koha
  training on a running library system, with assignments scored from the work trainees actually do.
- **Custom websites** for libraries and institutions, built by the same team
  ([kohasolutions.com/custom-website](https://kohasolutions.com/custom-website)).
- **Services** for libraries that run their own Koha: installation, migration from other systems, support,
  customisation, RFID and multilingual catalogues ([kohasolutions.com/koha-services](https://kohasolutions.com/koha-services)).

The tools in this organisation are free and open source, built from the problems we solve for libraries every day.
Practical answers to everyday Koha questions are in our [knowledge base](https://kohasolutions.com/knowledge-base).

**Talk to us:** [kohasolutions.com/contact](https://kohasolutions.com/contact) ·
[LinkedIn](https://www.linkedin.com/company/kohasolutions) · [YouTube](https://www.youtube.com/@kohasolutions) ·
[GitHub](https://github.com/kohasolutions)
<!-- about:end -->

## Licence

MIT, see [LICENSE](LICENSE).

---

Not affiliated with or endorsed by the Koha Community; Koha is free software at https://koha-community.org.
