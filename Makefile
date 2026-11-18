# Windfall — build orchestration
#
# Targets marked [VM] run ON THE BUILD VM (Ubuntu 24.04), as root.
# 'lint' and 'test-local' run anywhere with bash, shellcheck, haproxy and python3.

SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help kernel provision seed harden verify finalize status logs lint test-local

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
	@echo ""
	@echo "  Order: kernel -> reboot -> kernel -> provision -> seed -> (solve by hand)"
	@echo "         -> harden -> reboot -> verify -> finalize"

define need_root
@[[ $$EUID -eq 0 ]] || { echo "Run with sudo: sudo make $@"; exit 1; }
endef

kernel: ## [VM] Stage 0 — install/pin the target kernel (run twice, reboot between)
	$(need_root)
	bash build/00-kernel.sh

provision: ## [VM] Stage 1 — packages, users, flags, services
	$(need_root)
	bash build/01-provision.sh

seed: ## [VM] Stage 2 — Windmill workspace content; retires the default admin
	$(need_root)
	bash build/02-seed-windmill.sh

harden: ## [VM] Stage 3 — close unintended paths (reboot afterwards)
	$(need_root)
	bash build/03-harden.sh

verify: ## [VM] Pre-submission verification suite (after the post-harden reboot)
	$(need_root)
	bash build/verify.sh

finalize: ## [VM] Wipe credentials, logs and this repo; power off (LAST step)
	$(need_root)
	bash build/04-finalize.sh

status: ## [VM] Show service state
	systemctl --no-pager status haproxy windmill postgresql ssh | grep -E 'Loaded|Active|●'

logs: ## [VM] Tail the Windmill journal
	journalctl -u windmill -f

lint: ## Static checks: bash -n + shellcheck on every script
	@for f in build/*.sh build/lib/*.sh tests/*.sh tools/*.sh; do bash -n "$$f" || exit 1; done
	shellcheck -x -S warning build/*.sh build/lib/common.sh tests/*.sh tools/*.sh
	python3 -m py_compile build/cleanup/pagecache-heal.py
	@echo "lint OK"

test-local: ## Off-VM tests: HAProxy front-end behaviour + seed flow against a mock API
	bash tests/run-local-tests.sh
