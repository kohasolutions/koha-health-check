# make lint        shellcheck on every script (Docker, pinned version)
# make test-unit   the bats unit tests in a throwaway container (Docker); IMAGE=… to use another image
# make readme      write the checks table and the company block into README.md
# make test        lint and unit tests
.PHONY: lint test-unit readme test
IMAGE ?= debian:trixie
SCRIPTS = koha-health-check.sh $(wildcard checks/*.sh) $(filter-out %.md,$(wildcard tests/stubs/*)) tests/fetch-tools.sh tests/run.sh
lint:
	docker run --rm -v "$(CURDIR):/mnt:ro" -w /mnt koalaman/shellcheck:v0.10.0 $(SCRIPTS)
test-unit:
	bash tests/fetch-tools.sh
	docker run --rm --entrypoint bash -v "$(CURDIR):/src:ro" $(IMAGE) -c 'command -v xmlstarlet >/dev/null || { apt-get update -qq && apt-get install -y -qq xmlstarlet >/dev/null; }; bash /src/tests/run.sh'
readme:
	node tools/checks-table.mjs
	node tools/sync-about.mjs
test: lint test-unit
