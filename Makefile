SHELL := /bin/sh

.DEFAULT_GOAL := help

# First run:  make env-init && make license && make bootstrap
# Daily:      make up / make down   (make up unseals vault-s for you)

# Compose stacks, one project each (gold-<stack>). See compose/README.md.
STACKS  := seal oss ent data app
NETWORK := gold-internal
NODE    ?=
CLUSTER ?= oss
ROLE    ?= backend-app

.PHONY: help check trust untrust trust-status clock-sync status ps volumes network ports-check compose-config env-init license license-status \
	gen-certs certs-reissue certs-status \
	vault-bootstrap unseal seal-up seal-down seal-token-status vault-up vault-down vault-status vault-recreate vault-login \
	data-up data-down psql db-rotate-root \
	tf-seal tf-oss tf-ent tf-all tf-plan-all tf-destroy seed trust-bundle \
	rotator-bootstrap agents-status agents-recover rotate-now rotation-test \
	app-build app-up app-down app-rebuild open images \
	up down bootstrap verify verify-app verify-airlock migrate-back doctor backup clean-slate \
	$(addsuffix -logs,$(STACKS))

help: ## Show available commands
	@awk 'BEGIN {FS = ":.*## "; printf "Goldie Locks — Podman + Make + Terraform\n"} \
	  /^# ── / {gsub(/─/, ""); gsub(/^# +| +$$/, ""); printf "\n%s\n", $$0} \
	  /^[a-zA-Z0-9_-]+:.*## / {printf "  %-20s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@printf '\nStacks (each has <stack>-logs):\n  %s\n' "$(STACKS)"

# ── Podman ────────────────────────────────────────────────────────────────────

check: ## Verify Podman machine, compose provider, VM clock, memory and host tools
	@./scripts/podman-check.sh

status: ## Show this project's containers and network
	@podman ps -a --filter name=^gold- --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
	@podman network exists $(NETWORK) && echo '$(NETWORK): present' || echo '$(NETWORK): not created'

ps: ## List this project's containers
	@podman ps -a --filter name=^gold-

volumes: ## List this project's named volumes and whether a container uses them
	@for v in $$(podman volume ls -q --filter name=^gold-); do \
		used=$$(podman ps -a --filter volume=$$v --format '{{.Names}}' | tr '\n' ' '); \
		data=$$(podman volume inspect $$v --format '{{index .Labels "io.gold.data"}}'); \
		printf '  %-40s %-11s %s\n' "$$v" "$${data:+persistent}" "$${used:-(unattached)}"; \
	done

network: ## (changes state) Create the gold-internal network if absent
	@./scripts/network.sh
	@echo "$(NETWORK): ready"

ports-check: ## Report host ports this stack wants that something else already holds
	@./scripts/ports-check.sh

compose-config: ## Validate every compose.yaml
	@for stack in $(STACKS); do \
		./scripts/compose.sh "$$stack" config --quiet || exit $$?; \
		echo "compose/$$stack/compose.yaml: ok"; \
	done

clock-sync: ## (changes state) Step the Podman VM's clock to the host's (after the Mac slept)
	@./scripts/clock-sync.sh

env-init: ## (changes state) Create .env from .env.example; never overwrites
	@./scripts/env-init.sh

license: ## (changes state) Install the Vault Enterprise licence: make license [LICENSE_FILE=path] [FORCE=1]
	@./scripts/license.sh

license-status: ## Is the Vault Enterprise licence file present? (never prints it)
	@./scripts/license.sh --status

define STACK_LOGS
$(1)-logs: ## Follow $(1) logs
	@./scripts/compose.sh "$(1)" logs -f
endef
$(foreach stack,$(STACKS),$(eval $(call STACK_LOGS,$(stack))))

# ── TLS ───────────────────────────────────────────────────────────────────────

gen-certs: ## (changes state) Create the lab CA and the Vault listener certificate; idempotent
	@./scripts/gen-certs.sh

certs-reissue: ## (changes state) Re-sign the listener certificate and SIGHUP running nodes
	@./scripts/gen-certs.sh --reissue

certs-status: ## Show issuer, expiry and SANs of the listener certificate
	@./scripts/gen-certs.sh --status

trust: ## (sudo) Trust the lab CA in the macOS System keychain (browsers, /usr/bin/curl) so both Vault UIs load
	@./scripts/trust.sh trust

untrust: ## (sudo) Remove the lab CA from the macOS System keychain
	@./scripts/trust.sh untrust

trust-status: ## Is the lab CA trusted, and does macOS accept both Vault UIs?
	@./scripts/trust.sh status

# ── Vault ─────────────────────────────────────────────────────────────────────

vault-bootstrap: ## (changes state) Initialize vault-s, vault-oss and vault-ent on fresh volumes; idempotent
	@./scripts/vault-bootstrap.sh

unseal: ## (changes state) Unseal vault-s (idempotent); vault-oss and vault-ent then unseal themselves
	@./scripts/vault-unseal.sh

seal-up: ## (changes state) Start vault-s, unseal it, then the seal rotator and both seal agents
	@./scripts/seal-up.sh

seal-down: ## (changes state) Stop the seal stack; running nodes keep serving but cannot restart unsealed
	@./scripts/compose.sh seal stop

seal-token-status: ## Is the seal token each running node holds still accepted by vault-s, and where is it from?
	@./scripts/seal-token-status.sh

vault-up: ## (changes state) Cold start: vault-s, unseal, seal agents, then vault-oss and vault-ent (auto-unseal)
	@./scripts/vault-up.sh

vault-down: ## (changes state) Stop vault-oss, vault-ent, then the seal stack (containers and volumes are kept)
	@./scripts/compose.sh ent stop 2>/dev/null || true
	@./scripts/compose.sh oss stop 2>/dev/null || true
	@./scripts/compose.sh seal stop 2>/dev/null || true

vault-status: ## Show the three Vault nodes: container, init, seal, HA role, Raft index, version
	@./scripts/vault-status.sh

vault-recreate: ## (changes state) Recreate a node keeping its data, on the seal agent's current token: make vault-recreate NODE=oss|ent
	@./scripts/vault-recreate.sh $(NODE)

vault-login: ## Print the export line that points your shell's vault CLI at a node: make vault-login NODE=oss|ent|seal
	@./scripts/vault-login.sh $(or $(NODE),oss)

# ── Data ──────────────────────────────────────────────────────────────────────

data-up: ## (changes state) Start PostgreSQL (generates .secrets/postgres/ once)
	@./scripts/data-up.sh

data-down: ## (changes state) Stop PostgreSQL; its volume is kept
	@./scripts/compose.sh data stop

psql: ## Superuser psql shell in the changing_locks database
	@podman exec -it gold-postgres psql -U postgres -d "$$(bash -c '. ./scripts/common.sh && gold_conf GOLD_DB_NAME')"

db-rotate-root: ## (changes state) Rotate both Vaults' PostgreSQL passwords; only Vault knows them afterwards
	@./scripts/db-rotate-root.sh

# ── Terraform ─────────────────────────────────────────────────────────────────

tf-seal: ## (changes state) Apply terraform/vault-seal (vault-s: AppRoles for the seal rotator and seal agents)
	@./scripts/tf.sh vault-seal apply

tf-oss: ## (changes state) Apply terraform/vault-oss (engines, PKI, database, policies, AppRoles)
	@./scripts/tf.sh vault-oss apply

tf-ent: ## (changes state) Apply terraform/vault-ent (namespace app-production and the same target)
	@./scripts/tf.sh vault-ent apply

tf-all: ## (changes state) data-up, every root in order, the trust bundle and the KV seed
	@$(MAKE) --no-print-directory data-up
	@$(MAKE) --no-print-directory tf-seal
	@$(MAKE) --no-print-directory tf-oss
	@$(MAKE) --no-print-directory tf-ent
	@$(MAKE) --no-print-directory trust-bundle
	@$(MAKE) --no-print-directory seed

tf-plan-all: ## Plan every root; fails if any has changes
	@for r in vault-seal vault-oss vault-ent; do \
		out=$$(mktemp); code=0; ./scripts/tf.sh $$r plan >$$out 2>&1 || code=$$?; \
		case $$code in \
		0) echo "$$r: No changes." ;; \
		2) echo "$$r: CHANGES PENDING" >&2; grep -E '^  [#~+-]|Plan:' $$out >&2; rm -f $$out; exit 2 ;; \
		*) cat $$out >&2; rm -f $$out; exit $$code ;; \
		esac; rm -f $$out; \
	done

tf-destroy: ## (changes state) Destroy every root in reverse order; type DESTROY to confirm
	@printf 'This removes engines, roles, AppRoles and policies from all three Vaults. Type DESTROY: '; \
		read answer; [ "$$answer" = DESTROY ] || { echo "Aborted."; exit 1; }
	@./scripts/tf.sh vault-ent destroy
	@./scripts/tf.sh vault-oss destroy
	@./scripts/tf.sh vault-seal destroy

trust-bundle: ## (changes state) Write both PKI roots (from Terraform) to .secrets/vault/trust-bundle.pem
	@./scripts/trust-bundle.sh

seed: ## (changes state) Seed KV data (config, static versions, migration state) on both Vaults; create-only
	@./scripts/vault-seed.sh

# ── Identity ──────────────────────────────────────────────────────────────────

rotator-bootstrap: ## (changes state) Deliver the three rotators' own credentials (the only ones handed over); idempotent
	@./scripts/rotator-bootstrap.sh

agents-status: ## Every machine identity: rotator, credential, secret-id expiry, last rotation; seal agents and tokens
	@./scripts/agents-status.sh

agents-recover: ## (changes state) Re-deliver a rotator credential that cannot log in; restart rejected seal agents
	@./scripts/agents-recover.sh

rotate-now: ## (changes state) Rotate one secret-id now: make rotate-now CLUSTER=oss|ent|seal ROLE=<role>
	@./scripts/rotate-now.sh "$(CLUSTER)" "$(ROLE)"

rotation-test: ## (changes state) Self-healing tests: breaks credentials on purpose, every case must heal
	@./scripts/test-rotation.sh

# ── App ───────────────────────────────────────────────────────────────────────

app-build: ## (changes state) Build the backend, airlock and frontend images (TARGETS="backend" for one)
	@./scripts/app-build.sh $(TARGETS)

app-up: ## (changes state) Start the rotators, AirLock, backend and frontend (builds images if missing)
	@./scripts/app-up.sh

app-down: ## (changes state) Stop the app stack
	@./scripts/compose.sh app stop

app-rebuild: ## (changes state) Rebuild the images and recreate the services (after editing app/)
	@./scripts/app-build.sh $(TARGETS)
	@./scripts/compose.sh app up -d --force-recreate airlock backend frontend
	@./scripts/compose.sh app rm -f volume-init

open: ## Print the UI and Vault addresses
	@bash -c '. ./scripts/common.sh && \
		echo "Goldie Locks:  http://127.0.0.1:$$(gold_conf GOLD_PORT_WEB)/" && \
		echo "Migration:     http://127.0.0.1:$$(gold_conf GOLD_PORT_WEB)/#migration" && \
		echo "Vault OSS UI:  https://localhost:$$(gold_conf GOLD_PORT_VAULT_OSS)/ui" && \
		echo "Vault Ent UI:  https://localhost:$$(gold_conf GOLD_PORT_VAULT_ENT)/ui   (namespace app-production)"'

images: ## (changes state) Build or publish versioned images: make images ACTION=build|push|build-and-push
	@./scripts/application-images.sh $(or $(ACTION),build)

# ── Lifecycle ─────────────────────────────────────────────────────────────────

up: ## (changes state) Start everything from a stopped machine: vault (with unseal), data, app
	@$(MAKE) --no-print-directory vault-up
	@$(MAKE) --no-print-directory data-up
	@$(MAKE) --no-print-directory app-up

down: ## (changes state) Stop app, data and vault; containers and volumes are kept
	@./scripts/compose.sh app stop 2>/dev/null || true
	@./scripts/compose.sh data stop 2>/dev/null || true
	@$(MAKE) --no-print-directory vault-down

bootstrap: ## (changes state) First run, from zero to verified. Idempotent
	@./scripts/bootstrap.sh

# ── Tests ─────────────────────────────────────────────────────────────────────

verify: ## End-to-end checks of every section (vault, database, identity, app)
	@./scripts/verify.sh

verify-app: ## CRUD, encrypted persistence, Transit routing, pool rotation, TLS reload (through the UI's API)
	@./scripts/verify-app.sh

verify-airlock: ## AirLock: value-free inventories, idempotent all-version transfer, stored proof
	@./scripts/verify-airlock.sh

migrate-back: ## (changes state) Move every authority back to OSS through the app's own reverse workflow
	@./scripts/reset-migration-demo.sh

# ── Maintenance ───────────────────────────────────────────────────────────────

doctor: ## Explain what is wrong and which command fixes it (read-only)
	@./scripts/doctor.sh

backup: ## (changes state) Raft snapshots of all three nodes, pg_dump, and .secrets into backups/<timestamp>/
	@./scripts/backup.sh

clean-slate: ## (changes state) DESTRUCTIVE: remove containers and volumes, move credentials aside (backup first; type DELETE)
	@./scripts/clean-slate.sh
