# make lint        shellcheck on every script (Docker, pinned version)
# make test-unit   the bats unit tests in a throwaway container (Docker); IMAGE=… to use another image
# make test        both
.PHONY: lint test-unit test
IMAGE ?= debian:trixie
SCRIPTS = koha-health-check.sh checks/*.sh tests/stubs/curl tests/stubs/pgrep tests/stubs/yaz-client tests/stubs/dpkg tests/stubs/koha-mysql tests/stubs/koha-list tests/stubs/id tests/stubs/koha-functions.sh tests/fetch-tools.sh
lint:
	docker run --rm -v "$(CURDIR):/mnt:ro" -w /mnt koalaman/shellcheck:v0.10.0 $(SCRIPTS)
test-unit:
	bash tests/fetch-tools.sh
	docker run --rm --entrypoint bash -v "$(CURDIR):/src:ro" $(IMAGE) -c 'command -v xmlstarlet >/dev/null || { apt-get update -qq && apt-get install -y -qq xmlstarlet >/dev/null; }; cp -r /src /w && /w/tests/.cache/bats-core-1.11.1/bin/bats /w/tests/unit.bats'
test: lint test-unit
