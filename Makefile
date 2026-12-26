.PHONY: check fmt test unit integration terminal install

NVIM ?= nvim
export NVIM
HEADLESS = "$(NVIM)" --headless -u NONE -i NONE -n -l

check:
	hk check --all --check
	$(MAKE) test

fmt:
	hk fix --all --no-stage

test: unit integration

unit:
	$(HEADLESS) tests/unit/run.lua

integration:
	$(HEADLESS) tests/integration/run.lua

terminal:
	python3 tests/pty/run.py

# Installation is explicit. No test or rendering target downloads a Meruni module.
install:
	$(HEADLESS) scripts/install.lua

.PHONY: promo
promo:
	python3 scripts/promo/render.py
