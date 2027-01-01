# One entry point for all commands. See docs/DEVELOPMENT.md.

.PHONY: setup deps up down logs ps test check test-unit test-functional test-simulator test-pipeline test-phase2 test-security test-recovery test-v2 test-load test-stress \
	simulate setup-alarm setup-customers sync-tokens backup backup-local restore-local gvm-snapshot tf-init tf-validate configure-access plan apply deploy deploy-vm sync rebuild gvm-up gvm-down gvm-status gvm-ssh gvm-logs destroy edge-up edge-down edge-bridge \
	v2-tf-init v2-tf-validate v2-plan v2-apply v2-destroy k8s-deploy k8s-status k8s-backup k8s-destroy v2-demo-pubsub v2-demo-restore v2-lb-enable v2-lb-restore client-vm-up client-vm-down client-vm-status client-vm-ssh \
	demo-guide demo-01-tests demo-02-cloud-status demo-03-security demo-04-pipeline demo-05-alarm demo-06-recovery demo-07-finops

LOAD_DEMO ?= true
TF_DIR := terraform
TF_V2_DIR := terraform-v2
CLIENT_VM_NAME ?= sda-iot-client-vm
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
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_customers.py' -v
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_phase5_v2.py' -v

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

test-v2: deps
	pixi run --locked python -m unittest discover -s tests/functional -p 'test_phase5_v2.py' -v

setup-alarm: deps
	TB_BASE_URL=$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}} pixi run --locked python scripts/setup_alarm.py --trigger

setup-customers: deps
	TB_BASE_URL=$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}} pixi run --locked python scripts/setup_customers.py

sync-tokens: deps
	TB_BASE_URL=$${TB_BASE_URL:-http://localhost:$${TB_HTTP_PORT:-9090}} pixi run --locked python scripts/sync_device_tokens.py --devices "$(SIMULATOR_DEVICES)"

backup:
	./scripts/backup cloud

backup-local:
	./scripts/backup local

restore-local:
	@test "$${BACKUP_FILE:-}" != "" || { echo "Set BACKUP_FILE=backups/<file>.sql.gz before running restore-local."; exit 1; }
	./scripts/restore "$$BACKUP_FILE"

gvm-snapshot:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		snap_name="$${VM_NAME}-manual-$$(date -u +%Y%m%d%H%M%S)"; \
		gcloud compute disks snapshot "$$VM_NAME" \
			--project="$$PROJECT_ID" \
			--zone="$$ZONE" \
			--storage-location="$$REGION" \
			--snapshot-names="$$snap_name"'

edge-up:
	@set -eu; \
	if ! docker compose -f edge/compose.yaml up -d; then \
		echo "Compose bind-mount failed (e.g. macOS Desktop permissions); starting inline edge-broker on 127.0.0.1:1884..."; \
		docker compose -f edge/compose.yaml down >/dev/null 2>&1 || true; \
		docker rm -f edge-broker >/dev/null 2>&1 || true; \
		conf="$$(cat edge/mosquitto.conf)"; \
		docker run -d --name edge-broker --restart unless-stopped -p 127.0.0.1:1884:1884 \
			-e "MOSQUITTO_CONF=$$conf" \
			eclipse-mosquitto:2 \
			sh -c 'printf "%s\n" "$$MOSQUITTO_CONF" > /tmp/mosquitto.conf && exec mosquitto -c /tmp/mosquitto.conf'; \
	fi

edge-down:
	docker compose -f edge/compose.yaml down
	@docker rm -f edge-broker >/dev/null 2>&1 || true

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
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute instances start "$$VM_NAME" --project="$$PROJECT_ID" --zone="$$ZONE"'

gvm-down:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute instances stop "$$VM_NAME" --project="$$PROJECT_ID" --zone="$$ZONE"'

gvm-status:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute instances describe "$$VM_NAME" --project="$$PROJECT_ID" --zone="$$ZONE" \
			--format="table(name,zone.basename(),status,networkInterfaces[0].accessConfigs[0].natIP:label=EXTERNAL_IP)"'

gvm-ssh:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute ssh "$$VM_NAME" --project="$$PROJECT_ID" --zone="$$ZONE" --tunnel-through-iap'

gvm-logs:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute ssh "$$VM_NAME" --project="$$PROJECT_ID" --zone="$$ZONE" --tunnel-through-iap --quiet \
			--command="sudo docker ps -a && if sudo docker ps -a --format '\''{{.Names}}'\'' | grep -q nginx; then echo '\''=== NGINX ==='\'' && sudo docker compose -f /opt/sda-mini-project/compose.yaml -f /opt/sda-mini-project/compose.cloud.yaml logs --tail=30 nginx; fi && echo '\''=== THINGSBOARD ==='\'' && sudo docker compose -f /opt/sda-mini-project/compose.yaml logs --tail=30 thingsboard"'

# Ordered presentation evidence targets (run 'make demo-guide' for instructions).
demo-guide:
	./scripts/demo guide

demo-01-tests:
	./scripts/demo 01-tests

demo-02-cloud-status:
	./scripts/demo 02-cloud-status

demo-03-security:
	./scripts/demo 03-security

demo-04-pipeline: deps
	./scripts/demo 04-pipeline

demo-05-alarm: deps
	./scripts/demo 05-alarm

demo-06-recovery:
	./scripts/demo 06-recovery

demo-07-finops:
	./scripts/demo 07-finops

# Phase 5 (V2) isolated GKE, Kubernetes microservices, and Edge Client VM #2 targets.
v2-tf-init:
	pixi run --locked terraform -chdir=$(TF_V2_DIR) init

v2-tf-validate:
	pixi run --locked terraform -chdir=$(TF_V2_DIR) fmt -check -recursive
	pixi run --locked terraform -chdir=$(TF_V2_DIR) validate

v2-plan:
	pixi run --locked terraform -chdir=$(TF_V2_DIR) plan

v2-apply:
	pixi run --locked terraform -chdir=$(TF_V2_DIR) apply

v2-destroy:
	pixi run --locked terraform -chdir=$(TF_V2_DIR) destroy

k8s-deploy:
	./scripts/k8s_deploy.sh deploy

k8s-status:
	./scripts/k8s_deploy.sh status

k8s-backup:
	./scripts/backup k8s

k8s-destroy:
	./scripts/k8s_deploy.sh destroy

v2-demo-pubsub:
	./scripts/run_v2_pubsub_demo.sh prepare

v2-demo-restore:
	./scripts/run_v2_pubsub_demo.sh restore

v2-lb-enable:
	./scripts/configure_hybrid_lb.sh enable

v2-lb-restore:
	./scripts/configure_hybrid_lb.sh restore

client-vm-up:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute instances start "$(CLIENT_VM_NAME)" --project="$$PROJECT_ID" --zone="$$ZONE"'

client-vm-down:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute instances stop "$(CLIENT_VM_NAME)" --project="$$PROJECT_ID" --zone="$$ZONE"'

client-vm-status:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute instances describe "$(CLIENT_VM_NAME)" --project="$$PROJECT_ID" --zone="$$ZONE" \
			--format="table(name,zone.basename(),status,networkInterfaces[0].accessConfigs[0].natIP:label=EXTERNAL_IP)"'

client-vm-ssh:
	@bash -c 'set -euo pipefail; source ./scripts/gcp_env.sh; resolve_gcp_env; \
		gcloud compute ssh "$(CLIENT_VM_NAME)" --project="$$PROJECT_ID" --zone="$$ZONE" --tunnel-through-iap'

destroy:
	pixi run --locked terraform -chdir=$(TF_DIR) destroy
