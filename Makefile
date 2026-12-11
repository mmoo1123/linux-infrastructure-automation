.PHONY: lint test validate

lint:
	shellcheck scripts/*.sh

test:
	bats tests/

validate: lint test
