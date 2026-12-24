# How koha-health-check is built, and why

This page is for anyone reading the code: a reviewer, a contributor, or an administrator deciding whether to run
it as root on a production server. It explains the approach in one sitting; each file then has a short header
saying what it decides.

## 1. The promise: read-only, always

The tool runs as root on a library's live server, so the first design rule is that **it changes nothing**. It does
not start, stop, restart, write, delete or repair. Every problem it finds comes with the command that fixes it,
printed for a person to read and run.

How that is kept true, rather than just stated:

| Guard | Where |
|---|---|
| Checks only read files and ask questions: `SELECT`, `curl` to 127.0.0.1, a record count from the search engine, a greeting to the mail server (no login, no message), process and service status | every file in `checks/` |
| No check calls a Koha command that writes (`koha-plack --start`, `koha-upgrade-schema` …); those appear only inside the *fix* text | review rule, see §6 |
| Unit test: the fixture server's every file, mode and size is identical before and after a run, including a run where everything fails | `tests/unit.bats` "the tool changes nothing" |
| Live test: files of `/etc`, `/var/lib/koha` and the backups, the whole database and the running services are compared before and after a run on a real Koha | `tests/live.sh` |

## 2. Shape: an engine and one file per area

```
koha-health-check.sh      the engine: options, the check registry, results, text and JSON output, exit code
checks/10-instances.sh    one area per file; files run in name order
checks/20-web.sh
checks/25-system.sh
checks/30-plack.sh
checks/40-database.sh
checks/50-search.sh
checks/60-jobs.sh
checks/70-cron.sh
checks/80-mail.sh
checks/85-errors.sh
checks/90-backups.sh
```

The release is one file: `tools/build.sh` puts the check files into the engine.

A check file registers functions and the engine decides when to call them:

```bash
khc_register server   check_apache_running     # once per server
khc_register instance check_plack              # once per Koha instance, with the instance name as $1
```

A check reports through one function, so every finding has the same shape in the text report, in JSON, and in
the tests:

```bash
khc_result STATUS ID TITLE DETAIL FIX KB-SLUG
khc_result fail plack.running "Plack is on in Apache but not running: pages show 502 Proxy Error" "" \
  "sudo koha-plack --start mylib" koha-plack-502-error
```

- `ID` is stable (`area.thing`). Monitoring systems key on it, so an id is never renamed.
- `TITLE` says what *is*, in words a librarian understands ("Apache is not running"), not what was tested.
- `FIX` is ready to paste. `KB-SLUG` points at the article on kohasolutions.com that explains the cause.

**Dependent checks stop early.** If an instance's `koha-conf.xml` cannot be read, or its database cannot be
reached, the instance checks after it would all fail for the same reason. Such a check returns 1 and the engine
moves on to the next instance, so the report shows the cause once instead of a cascade.

## 3. Asking Koha, not guessing

The checks follow Koha's own logic wherever Koha has it, so the tool agrees with Koha on what "running" or
"up to date" means:

| Question | Answered by | Why not our own code |
|---|---|---|
| Is Plack (Zebra, the worker …) running? | `is_plack_running` etc. from Koha's `/usr/share/koha/bin/koha-functions.sh`, sourced at run time | Since Koha 26.x a server may run these as systemd units or as SysV daemons; Koha's `koha_init_backend` decides which, and we use that same decision. Always called through `khc_koha`: Koha's functions are not written for `set -u`, and under it a running service looked stopped (found by the live test) |
| Is the instance enabled? Is Plack switched on? | the `Include` lines in the instance's Apache file | exactly the lines `koha-enable` / `koha-plack --enable` write |
| Can Koha reach its database? | `koha-mysql <instance>` | the same user, password, host and TLS settings Koha uses |
| Are database updates pending? | `$VERSION` in `Koha.pm` through Koha's `TransformToNum` rule, against `systempreferences.Version` | that is the comparison Koha makes before it shows the update screen |
| How many records can searches find? | the search engine itself (`yaz-client` for Zebra, `_count` for Elasticsearch), against `biblio` | index files can exist and still be empty or half built |
| Which mail server? | the default in `smtp_servers`, else `koha-conf.xml`, else localhost:25 | the order of `Koha::SMTP::Servers::get_default` |
| Has a job waited an hour? | "an hour ago" in the instance's `<timezone>` (`khc_ago`) | Koha writes job and notice times in that zone, which may not be the server's |
| Until when does the system get security updates? | the system's own list (`distro-info-data`), else a short built-in one | dates in a script go stale; a release neither list knows is "could not check", not a guess |
| Is this Koha old? | its version number, which is its date (26.05 is May 2026) | which releases the community maintains changes twice a year; the age does not need a list |
| Which ports and host names? | every `<VirtualHost>` and `ServerName` in the instance's Apache file | servers often move the default ports 80 / 8080 |

Koha's helper file is **sourced, not copied**: this repository contains none of Koha's (GPL) code and stays MIT.

## 4. Never hang, never cascade

- Every external command runs under `timeout` (`KHC_TIMEOUT`, 15 s by default). A database that accepts the
  connection and never answers becomes a finding, not a frozen terminal.
- Web checks ask `127.0.0.1` with the site's own `Host` name (`curl --resolve`), so the answer does not depend on DNS,
  the firewall, or where the tool is run from.
- `set -uo pipefail` without `-e`: a failing command inside a check is evidence to report, not a reason to stop.

**"Could not check" is never a pass.** A check asks the database through `khc_query`; when the database refuses the
question, the finding is a ⚠ that says what could not be checked.

**Passwords stay out of the process list and the report.** The Zebra and Elasticsearch logins are handed to
`yaz-client` and `curl` on stdin, never as arguments, and a login inside a node's URL is cut before it is shown.

**⚠ or ✗?** A stopped service is ✗. Work waiting behind a service that runs is ⚠: one long import can hold a queue
for an hour on a healthy server.

**Log lines are judged by what they say.** Apache files every line a Koha script prints under "error", including
Perl's harmless warnings, so `logs.errors` looks for the words of real failures. Dates, addresses, clients and record
numbers are removed so that one error is one finding with a count, and no reader's address reaches the report.

## 5. Output for people and for machines

- **Text** (default): grouped by server, then instance; ✓ ⚠ ✗, and under each problem its evidence, the fix and the
  article. ASCII marks when the terminal is not UTF-8 or with `--ascii`; colour only on a terminal, never with
  `NO_COLOR` set.
- **JSON** (`--json`): one object with `summary` and `results[]` (`id`, `scope`, `status`, `title`, `detail`, `fix`,
  `kb`). Written by the engine's own escaper, so the tool needs no `jq` on the server.
- **Exit code:** 0 all passed, 1 warnings only, 2 a failure, 3 the tool was called wrongly. Cron and any monitoring
  system can act on it without reading the output.

## 6. Testing: every verdict is produced on purpose

Two layers, the same as every Koha Solutions tool:

1. **Unit tests** (`tests/unit.bats`, run in CI on every push). A fixture server (`tests/fixtures/server`) built from
   Koha's own templates is healthy as it is. Each test breaks **one** thing (a module switched off, Plack stopped, a
   wrong database password, a 500 from the staff interface, a log line) and asserts the exact finding, its fix and the
   article it links. The commands the checks call are replaced by small stand-ins (`tests/stubs`, documented in
   their README). Every check has a test for each verdict it can give.
2. **Live test** (`tests/live.sh`, before every release). It builds a server as a library has it (Debian with systemd,
   MariaDB, Koha from Koha's package repository) and tests the single released file on it. Each scenario in
   `tests/live/scenarios.sh` causes one problem with the same commands or accidents that cause it in life, expects the
   finding, then repairs it **with the fix the tool printed** and expects a pass, so wrong advice fails the test
   too. It writes `TESTED.md` and `test-run.txt`. `tools/release.sh` refuses to publish a file whose checksum is not
   the one in that log.

## 7. Adding a check

1. Pick the file for its area in `checks/` (or add `NN-area.sh`; the number sets the order).
2. Write `check_<name>()`, register it as `server` or `instance`, end it with `return 0` (or `return 1` only if the
   checks after it can no longer mean anything).
3. Report with `khc_result`. Choose an id that is new and will not need renaming; give a fix that is safe to paste;
   link the article that explains the cause.
4. Read only. If you need a command that could change something, it belongs in the fix text, not in the check.
5. Describe it in a `#:` line at the top of the file and run `make readme`: the README's table is made from these
   lines, and CI fails when an id is reported but not described, or described but not reported.
6. Add unit tests: the healthy fixture stays all ✓, and one test per ⚠ / ✗ the check can give, asserting the fix.
7. `make test` (shellcheck + unit tests) must pass.
