STYLUA ?= stylua

.PHONY: test lint format

test:
	nvim --headless -u NONE -l tests/run.lua $(SPEC)

lint:
	$(STYLUA) --check lua plugin tests

format:
	$(STYLUA) lua plugin tests
