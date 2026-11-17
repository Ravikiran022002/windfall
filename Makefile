# Windfall — build orchestration
#
# These targets run ON THE BUILD VM (Ubuntu 24.04), as root. They are not shipped
# inside the exported image; 03-harden.sh removes any copy it finds.

SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help provision seed harden verify all status logs

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
	@echo ""
	@echo "  Order: provision -> seed -> (test the full path by hand) -> harden -> verify"

define need_root
@[[ $$EUID -eq 0 ]] || { echo "Run with sudo: sudo make $@"; exit 1; }
endef

provision: ## Stage 1 — services, users, flags
	$(need_root)
	bash build/01-provision.sh

seed: ## Stage 2 — realistic Windmill workspace content
	$(need_root)
	bash build/02-seed-windmill.sh

harden: ## Stage 3 — close unintended paths, clean the image (DESTRUCTIVE, run last)
	$(need_root)
	@echo "This deletes the credential caches and build artefacts from this VM."
	@echo "Copy /root/.windfall-credentials off the box FIRST."
	@read -p "Continue? [y/N] " a; [[ "$$a" == y ]] || exit 1
	bash build/03-harden.sh

verify: ## Run the pre-submission verification suite
	$(need_root)
	bash build/verify.sh

all: provision seed ## Provision and seed (harden is deliberately not included)

status: ## Show service state
	systemctl --no-pager status nginx windmill postgresql | grep -E 'Loaded|Active|●'

logs: ## Tail the Windmill journal
	journalctl -u windmill -f
