# One entry point for all commands. See docs/DEVELOPMENT.md.

.PHONY: setup deps up down logs ps test check test-unit test-functional test-simulator test-pipeline test-phase2 test-security test-recovery test-load test-stress \
	simulate setup-alarm backup backup-local restore-local gvm-snapshot tf-init tf-validate configure-access plan apply deploy deploy-vm sync rebuild gvm-up gvm-down gvm-status gvm-ssh gvm-logs destroy edge-up edge-down edge-bridge

LOAD_DEMO ?= true
TF_DIR := terraform
SIMULATOR_DEVICES ?= 3
SIMULATOR_INTERVAL ?= 2
SIMULATOR_COUNT ?= 0
SIMULATOR_MODE ?= local

setup: deps

deps:
	pixi install --locked

up:
	@set -eu; \
	docker compose up -d --wait postgres; \
	if [ "$$(docker compose exec -T postgres psql -U postgres -d thingsboard -tAc "SELECT to_regclass('public.queue') IS NOT NULL")" != "t" ]; then \
		echo "Initializing the ThingsBoard database"; \
		docker compose run --rm --no-deps -e INSTALL_TB=true -e LOAD_DEMO=$(LOAD_DEMO) thingsboard; \
	fi; \
	docker compose up -d thingsboard; \
	$(MAKE) check

down:
	docker compose down

logs:
	docker compose logs -f thingsboard

ps:
	docker compose ps

test:
	@set -eu; \
	trap 'status=$$?; docker compose down || true; exit $$status' EXIT; \
	$(MAKE) up

check:
	@set -eu; \
	http_port="$${TB_HTTP_PORT:-}"; \
	if [ -z "$$http_port" ] && [ -f .env ]; then \
		http_port="$$(awk -F= '/^TB_HTTP_PORT=/{print $$2}' .env | tail -n 1)"; \
	fi; \
	http_port="$${http_port:-9090}"; \
	base_url="http://127.0.0.1:$${http_port}"; \
	if [ "$$(docker compose exec -T postgres psql -U postgres -d thingsboard -tAc "SELECT to_regclass('public.queue') IS NOT NULL")" != "t" ]; then \
		echo "ThingsBoard database schema is missing"; \
		docker compose logs --tail=50 postgres thingsboard; \
		exit 1; \
	fi; \
	ready=0; \
	for i in $$(seq 1 90); do \
		if curl --fail --silent --output /dev/null "$${base_url}/"; then \
			ready=1; break; \
		fi; \
		sleep 2; \
	done; \
	if [ "$$ready" -ne 1 ]; then \
		echo "ThingsBoard web UI did not become ready at $${base_url}/"; \
		docker compose logs --tail=50 thingsboard; \
		exit 1; \
	fi; \
	if ! docker compose exec -T thingsboard bash -c 'echo > /dev/tcp/127.0.0.1/1883' 2>/dev/null; then \
		echo "ThingsBoard MQTT listener is not ready"; \
		docker compose logs --tail=50 thingsboard; \
		exit 1; \
	fi; \
	api_status=$$(curl --silent --output /dev/null --write-out '%{http_code}' "$${base_url}/api/health" || true); \
	if [ "$$api_status" != "200" ] && [ "$$api_status" != "401" ]; then \
		echo "ThingsBoard REST API health endpoint returned HTTP $$api_status"; \
		docker compose logs --tail=50 thingsboard; \
		exit 1; \
	fi; \
	echo "ThingsBoard database schema, web UI, MQTT listener, and REST API checks passed"

test-unit: deps
	pixi run --locked python -m unittest discover -s tests/simulator -v
	pixi run --locked python -m unittest discover -s tests -p 'test_configure_access.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_functions.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_edge_bridge.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_security.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_recovery.py' -v

test-functional: deps
	@set -eu; \
	trap 'status=$$?; docker compose down || true; exit $$status' EXIT; \
	$(MAKE) up; \
	TB_BASE_URL=$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}} pixi run --locked python -m unittest discover -s tests/functional -p 'test_api.py' -v; \
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_stack.py' -v; \
	RUN_DOCKER_RECOVERY_TEST=1 pixi run --locked python -m unittest discover -s tests/functional -p 'test_recovery.py' -v

test-simulator: deps
	pixi run --locked python -m unittest discover -s tests/simulator -v

simulate: deps
	TB_BASE_URL=$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}} pixi run --locked python -m simulator \
		--devices "$(SIMULATOR_DEVICES)" \
		--interval "$(SIMULATOR_INTERVAL)" \
		--count "$(SIMULATOR_COUNT)" \
		--mode "$(SIMULATOR_MODE)"

test-pipeline: deps
	pixi run --locked python -m unittest discover -s tests -p 'test_configure_access.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_functions.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_edge_bridge.py' -v

test-phase2: test-pipeline

test-security: deps
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_security.py' -v

test-recovery: deps
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_recovery.py' -v

setup-alarm: deps
	TB_BASE_URL=$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}} pixi run --locked python scripts/setup_alarm.py --trigger

backup:
	./scripts/backup cloud

backup-local:
	./scripts/backup local

restore-local:
	@test "$${BACKUP_FILE:-}" != "" || { echo "Set BACKUP_FILE=backups/<file>.sql.gz before running restore-local."; exit 1; }
	./scripts/restore "$$BACKUP_FILE"

gvm-snapshot:
	@set -eu; \
	project_id="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw project_id)"; \
	zone="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw zone)"; \
	region="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw region)"; \
	vm_name="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw vm_name)"; \
	snap_name="$${vm_name}-manual-$$(date -u +%Y%m%d%H%M%S)"; \
	gcloud compute disks snapshot "$$vm_name" \
		--project="$$project_id" \
		--zone="$$zone" \
		--storage-location="$$region" \
		--snapshot-names="$$snap_name"

edge-up:
	docker compose -f edge/compose.yaml up -d

edge-down:
	docker compose -f edge/compose.yaml down

edge-bridge: deps
	pixi run --locked python scripts/edge_bridge.py

# Run a short Python-based load smoke test. Starts local Docker only for localhost URLs.
test-load: deps
	@set -eu; \
	target_url="$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}}"; \
	case "$$target_url" in \
		http://localhost*|http://127.0.0.1*) \
			trap 'status=$$?; docker compose down || true; exit $$status' EXIT; \
			$(MAKE) up ;; \
	esac; \
	pixi run --locked locust -f tests/load/locustfile.py --headless -H "$$target_url" -u 1 -r 1 -t 10s --only-summary

# Run this target only against an approved preproduction environment.
test-stress: test-functional
	@test "$${ALLOW_STRESS_TEST:-}" = "yes" || { echo "Set ALLOW_STRESS_TEST=yes to confirm approval."; exit 1; }
	@test "$${TB_BASE_URL:-}" != "" || { echo "Set TB_BASE_URL to the approved preproduction URL."; exit 1; }
	@case "$$TB_BASE_URL" in *[!A-Za-z0-9._:/-]*) echo "TB_BASE_URL contains invalid characters."; exit 1;; esac
	@case "$$TB_BASE_URL" in https://*) ;; *) echo "Stress tests require an HTTPS preproduction URL."; exit 1;; esac
	@case "$$TB_BASE_URL" in *localhost*|*127.0.0.1*|*\[::1\]*) echo "Stress tests cannot target localhost."; exit 1;; esac
	pixi run --locked locust -f tests/load/locustfile.py --headless -H "$$TB_BASE_URL" -u 20 -r 2 -t 2m --only-summary

tf-init:
	pixi run --locked terraform -chdir=$(TF_DIR) init

tf-validate:
	pixi run --locked terraform -chdir=$(TF_DIR) fmt -check -recursive
	pixi run --locked terraform -chdir=$(TF_DIR) validate

ACCESS_MODE ?= restricted
configure-access:
	pixi run --locked python scripts/configure_access.py "$(ACCESS_MODE)"

plan: configure-access
	pixi run --locked terraform -chdir=$(TF_DIR) plan

apply: configure-access
	pixi run --locked terraform -chdir=$(TF_DIR) apply

deploy: apply
	./scripts/deploy

deploy-vm: apply
	./scripts/deploy

sync:
	./scripts/deploy

rebuild:
	FORCE_RECREATE=true ./scripts/deploy

gvm-up:
	@set -eu; \
	project_id="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw project_id)"; \
	zone="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw zone)"; \
	vm_name="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw vm_name)"; \
	gcloud compute instances start "$$vm_name" --project="$$project_id" --zone="$$zone"

gvm-down:
	@set -eu; \
	project_id="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw project_id)"; \
	zone="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw zone)"; \
	vm_name="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw vm_name)"; \
	gcloud compute instances stop "$$vm_name" --project="$$project_id" --zone="$$zone"

gvm-status:
	@set -eu; \
	project_id="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw project_id)"; \
	zone="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw zone)"; \
	vm_name="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw vm_name)"; \
	gcloud compute instances describe "$$vm_name" --project="$$project_id" --zone="$$zone" \
		--format='table(name,zone.basename(),status,networkInterfaces[0].accessConfigs[0].natIP:label=EXTERNAL_IP)'

gvm-ssh:
	@set -eu; \
	project_id="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw project_id)"; \
	zone="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw zone)"; \
	vm_name="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw vm_name)"; \
	gcloud compute ssh "$$vm_name" --project="$$project_id" --zone="$$zone" --tunnel-through-iap

gvm-logs:
	@set -eu; \
	project_id="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw project_id)"; \
	zone="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw zone)"; \
	vm_name="$$(pixi run --locked terraform -chdir=$(TF_DIR) output -raw vm_name)"; \
	gcloud compute ssh "$$vm_name" --project="$$project_id" --zone="$$zone" --tunnel-through-iap --quiet \
		--command="sudo docker ps -a && if sudo docker ps -a --format '{{.Names}}' | grep -q nginx; then echo '=== NGINX ===' && sudo docker compose -f /opt/sda-mini-project/compose.yaml -f /opt/sda-mini-project/compose.cloud.yaml logs --tail=30 nginx; fi && echo '=== THINGSBOARD ===' && sudo docker compose -f /opt/sda-mini-project/compose.yaml logs --tail=30 thingsboard"

destroy:
	pixi run --locked terraform -chdir=$(TF_DIR) destroy
