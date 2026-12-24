# Changelog

All notable changes to this project. Versions follow [Semantic Versioning](https://semver.org); check ids
(`plack.running` …) are part of the public interface and only change in a major version.

## [Unreleased]

### Added
- The engine: check registry, text report (✓ ⚠ ✗, ASCII fallback, colour only on a terminal), `--json`, exit codes
  0 / 1 / 2 / 3, a time limit on every external command, read-only by design (`docs/DESIGN.md`).
- Checks: Koha installed and its instances; `koha-conf.xml`; instance enabled; Apache running and its modules; OPAC
  and staff sites answer (ports and host names read from the instance's Apache file); Plack enabled, running,
  `proxy_http`, recent 502s; database connection, pending database updates, "MySQL server has gone away".
- Checks: search (Zebra or Elasticsearch running, the index compared with the catalogue, the indexer and its queue);
  background job workers and jobs waiting at "New"; cron, Koha's schedule files and when they last ran; mail (sending
  switched on, the mail server answers, notices waiting or failed).
- 68 unit tests on a fixture server, one or more for every verdict.
