# make lint        shellcheck on every script (Docker, pinned version)
# make test-unit   the bats unit tests in a throwaway container (Docker); IMAGE=… to use another image
# make readme      write the checks table and the company block into README.md
# make test-live   the live test on a real Koha server; writes TESTED.md and test-run.txt
# make release V=1.0.0   publish, if the live test of this exact file passed (tools/release.sh)
# make test        lint and unit tests
.PHONY: lint test-unit test-live readme release test
IMAGE ?= debian:trixie
SCRIPTS = koha-health-check.sh $(wildcard checks/*.sh) $(filter-out %.md,$(wildcard tests/stubs/*)) tests/fetch-tools.sh tests/run.sh tests/live.sh $(wildcard tests/live/*.sh) $(wildcard tools/*.sh)
lint:
	docker run --rm -v "$(CURDIR):/mnt:ro" -w /mnt koalaman/shellcheck:v0.10.0 $(SCRIPTS)
test-unit:
	bash tests/fetch-tools.sh
	docker run --rm --entrypoint bash -v "$(CURDIR):/src:ro" $(IMAGE) -c 'command -v xmlstarlet >/dev/null || { apt-get update -qq && apt-get install -y -qq xmlstarlet >/dev/null; }; bash /src/tests/run.sh'
readme:
	node tools/checks-table.mjs
	node tools/sync-about.mjs
test-live:
	bash tests/live.sh
release:
	bash tools/release.sh $(V)
test: lint test-unit
