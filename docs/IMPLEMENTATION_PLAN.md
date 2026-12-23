# Implementation Plan

## Goal

Build the platform in small phases. Keep the local Docker Compose stack working at every phase. The Makefile is the entry point for project commands.

A test gives evidence about the checks that it runs. It does not prove that the whole system has no defects. Test the complete local data path before cloud deployment.

## Phase 0 — Reproducible local stack

**Categories unlocked:** `docker`, `yaml`, `git`, `makefile` (Category I and II).

**Scope:** Run ThingsBoard CE and PostgreSQL with Docker Compose. Initialize a new database without manual commands. Verify database initialization, repeat startup, admin login, MQTT telemetry publish, and API read-back with `make test-functional`.

**Tasks:**

- `make up` waits for PostgreSQL to become healthy.
- If the ThingsBoard schema is missing, `make up` runs the ThingsBoard installer once. It loads the built-in demo data for local exploration.
- `make up` starts ThingsBoard after database setup.
- `make test` starts the local stack, checks the schema, web UI, REST API health endpoint, and MQTT listener, then stops the containers. It keeps the persistent volumes.
- `make test-functional` starts the normal stack and checks its web and API access. It then starts a separate Compose project with new volumes. The test creates a device there, publishes a unique MQTT value, and reads it through the REST API. It stops the normal stack when the tests finish and keeps its persistent volumes.
- The test removes its own temporary containers and volumes. It does not remove or reset the normal local volumes.
- Keep deployment and development docs accurate for implemented services and Make targets.

**Acceptance:**

- A new Compose volume initializes the schema and reaches the ThingsBoard API without manual SQL or installer commands.
- A second `make up` does not run the installer again.
- The test starts a separate stack, initializes its database, and does not run the installer again on repeat startup.
- The test publishes unique device telemetry through MQTT and reads the same value from ThingsBoard.
- The test removes only its temporary stack. The normal local stack containers stop after tests, but its data remains in persistent volumes.
- `docker compose config --quiet` passes.

**Not covered:** The test checks one device and one telemetry key in a temporary local stack. It does not test multiple devices, a sustained message rate, or cloud services. The automated test does not check the dashboard visually.

## Phase 1 — Terraform and VM

**Status:** Implemented and tested. `make destroy` removed the Phase 1 test resources.

**Categories unlocked:** `vm`, `terraform`, `IAM`, `FinOps` (Category I, II, IV, and V).

**Scope:** Create the Google Cloud VM and network with Terraform. Deploy the already tested Compose stack.

**Implemented:**

- Terraform creates the network, firewall, VM, static IP, service account, and database secret.
- Make targets configure access, validate Terraform, preview and apply changes, deploy the stack, and destroy managed resources.
- The deployment script installs the VM tools, reads the database password from Secret Manager, starts the stack, and checks the web UI and MQTT listener.
- The stack deployed successfully to a clean VM. The web UI returned HTTP 200 after the firewall allowed the operator's current IP.
- `make destroy` removed 20 Terraform-managed resources. Checks after destroy found no Compute Engine instances, reserved addresses, disks, or running operations in the project.

**Not tested:** HTTPS, MQTT over TLS, load, backup, restore, or the simulator-to-cloud data path. The deployed endpoints used HTTP and plain MQTT.

**Acceptance:** Terraform creates the VM from an empty project setup, and the deployment starts ThingsBoard without manual configuration. **Met** for the tested Google Cloud project. The deployed test resources were then destroyed.

**Phase 1 handoff:** To repeat this test, use the cloud setup and deployment steps in `docs/DEVELOPMENT.md` and `terraform/README`. Review `make plan` before `make deploy`. Remove resources with `make destroy` when the test ends. Keep local Terraform state until destroy completes. The current project-specific `terraform/terraform.tfvars` is local and ignored by Git; other operators must create their own file.

## Phase 2 — Simulator and Pub/Sub pipeline

**Status:** Implemented and tested from the cloud test host. The required PSU Proxmox edge-host test remains outstanding.

**Categories unlocked:** `cloud function`, `Cloud Build/Cloud Run`, `pub/sub`, `Monitoring`, `IoTs`, `multithreading`, `parallel programming`, `concurrency` (Category I, III, IV, and V). Phase 2b on the PSU Proxmox VM unlocks `proxmox` and full `Hybrid Clouds` (Category I and V).

**Scope:** Send simulator messages through Google Cloud Pub/Sub to ThingsBoard.

**Implemented:**

- Added the multithreaded IoT simulator (`simulator/`), ThingsBoard provisioning, and `IoT Sensor Fleet` dashboard setup.
- Added the local edge broker configuration (`edge/mosquitto.conf`) and MQTT-to-Pub/Sub bridge (`scripts/edge_bridge.py`).
- Added Terraform resources (`terraform/pipeline.tf`) for the `telemetry` Pub/Sub topic, debug pull subscription, least-privilege service accounts, device token secret in Secret Manager, source bucket, and Cloud Function Gen 2.
- Added the Cloud Function (`functions/main.py`) that validates `{device, ts, temperature, humidity, battery}`, drops invalid or unknown-device messages, and forwards valid telemetry to the ThingsBoard device REST API.
- Added unit tests (`tests/simulator/test_simulator.py`, `tests/test_configure_access.py`, `tests/functional/test_functions.py`, `tests/functional/test_edge_bridge.py`) and Make targets (`make test-simulator`, `make simulate`, `make test-phase2`, `make edge-up`, `make edge-down`, `make edge-bridge`).

**Recorded test results:**

- Local verification passed on 2026-12-23 after the Phase 0-3 fixes:
  - `make setup`, `docker compose config --quiet`, `docker compose -f edge/compose.yaml config --quiet`, `DOMAIN_NAME=example.com docker compose -f compose.yaml -f compose.cloud.yaml config --quiet`, `bash -n scripts/deploy`, and `make tf-validate` passed.
  - `make test-simulator` passed 10 tests. `make test-phase2` passed 24 tests (`test_configure_access.py` 5, `test_functions.py` 11, `test_edge_bridge.py` 8). `make test-security` passed 4 config tests (3 live tests skipped without `TB_SECURITY_URL`).
  - `make test-load` passed after `6680f3a` (11 requests, 0% failures, avg 17 ms, p95 33 ms).
  - `make test-functional` passed after the Phase 3 merge (`test_api.py` 3 tests in 0.471s, `test_stack.py` 4 tests in 120.330s). It removed the temporary stack and volumes and stopped the normal stack containers.
  - `make up && SIMULATOR_COUNT=3 SIMULATOR_INTERVAL=1 make simulate && make down` passed after `6680f3a` without a separate `make check` step (3 devices, 9 messages, 0 errors).
  - `make edge-up` -> `PUBSUB_DRY_RUN=true make edge-bridge` -> simulator (`--devices 3 --count 2`) logged all 6/6 dry-run messages with 0 errors. `make edge-down` removed the container and network.
  - Earlier on 2026-12-23 (before `6680f3a`), `make test` passed (49s).
- Remaining local gaps:
  - The local dashboard was not visually checked in these runs.
  - The Phase 2 cloud teardown resource count is not yet recorded here (only Phase 1's 20-resource destroy is recorded above).
  - No local Pub/Sub emulator integration test exists yet.
- End-to-end cloud test passed using `simulator -> Mosquitto (port 1884) -> scripts/edge_bridge.py -> Google Cloud Pub/Sub -> Cloud Function Gen 2 -> ThingsBoard CE VM`.
- The `IoT Sensor Fleet` dashboard displayed temperature, humidity, and battery data for `iot-sensor-01`, `iot-sensor-02`, and `iot-sensor-03` after updating `sda-iot-device-tokens` in Secret Manager and reloading the Cloud Function revision.
- The test used HTTP to reach ThingsBoard. It did not test HTTPS, MQTT over TLS, Cloud Scheduler, backups, or restore.
- The cloud test used `ACCESS_MODE=presentation`, which opened HTTP port 80. Do not use sensitive or production data until Phase 3 adds HTTPS.

**Required PSU edge-host test:** Deploy the simulator, Mosquitto, and bridge to the allocated PSU Proxmox VM. Configure safe Google Cloud authentication without storing credentials in Git. Send a unique test message from that VM and verify it in cloud ThingsBoard. Record the source VM and test result. Do not expose the MQTT broker publicly.

**Acceptance:** The recorded test proves the simulator-to-cloud path from its tested host. Phase 2 is complete for the project only after the PSU edge-host test is also recorded.

## Phase 3 — Domain and access security

**Status:** Implemented and verified live on `iot.jirakornsukmee.com` (2026-12-23). Change default ThingsBoard `sysadmin`/`tenant` passwords before final presentation.

**Categories unlocked:** `Security` (Category IV) and `Multiusers` (Category V).

**Scope:** Provide secure user and device access.

**Implemented & verified (2026-12-23):**

- Merged and hardened `compose.cloud.yaml`, `proxy/nginx.conf.template` (TLS 1.2/1.3, HSTS/CSP/XFO/nosniff, split auth rate limits, IPv4-only listeners, `${DOMAIN_NAME}` 301 redirect, MQTT/TLS `8883` stream proxy), and Certbot daily webroot renewal cron.
- Pointed Cloudflare DNS (`iot.jirakornsukmee.com`, `DNS only` / gray cloud) to the Terraform static IP and deployed with `ACCESS_MODE=presentation make deploy`.
- `curl -sS -I https://iot.jirakornsukmee.com/` returned `HTTP/2 200` with security headers and hidden Nginx version.
- `TB_SECURITY_URL=https://iot.jirakornsukmee.com` `test_security.py` passed **7/7** (0 skipped): HTTP-to-HTTPS `301`, valid Let's Encrypt cert, `Customer` role (`customer@thingsboard.org`) blocked with HTTP `403` on `/api/device`, plus all 4 config tests.
- `openssl s_client -connect iot.jirakornsukmee.com:8883` returned `Verify return code: 0 (ok)` (`CN=iot.jirakornsukmee.com`, issuer Let's Encrypt).
- Direct MQTTS (`8883`) telemetry publish and HTTPS REST read-back passed for `iot-sensor-01` (`temp=22.7`, `hum=62.81`, `bat=96.4`); `allow_mqtt` verified blocking unallowed egress IPs (note: campus multi-WAN NAT rotates egress IPs, so `/32` MQTTS rules can drop direct connections while the Pub/Sub HTTPS path is unaffected).
- Synced `iot-sensor-01..03` tokens to Secret Manager (`sda-iot-device-tokens` version 2) and verified **Pub/Sub -> Cloud Function Gen 2 (`sda-iot-telemetry-ingest`) -> `https://iot.jirakornsukmee.com`** end-to-end for all 3 devices (`31.11/51.11/91.11`, `32.22/52.22/92.22`, `33.33/53.33/93.33`).
- Verified VM resource usage on `e2-medium` (`1.6 GiB / 3.8 GiB` RAM used, `2.2 GiB` available, `768 KiB` swap, load `0.15`) and fixed missing `restart: unless-stopped` on `postgres` (`53fc161`) caught during `make gvm-down`/`gvm-up`.

**Acceptance:** Web and device traffic use valid TLS connections, and role isolation blocks `Customer` device creation with HTTP `403`. **Met** for `iot.jirakornsukmee.com` (change default ThingsBoard passwords before final presentation).

## Phase 4 — Backup and recovery

**Categories to unlock:** `Backup`, `Snapshot`, and `alert` (when paired with a ThingsBoard alarm rule demo).

**Scope:** Recover platform data after a failure.

**Tasks:**

- Add a backup script and Make target. Store backups in Cloud Storage with restricted access.
- Add scheduled backups and disk snapshots through Terraform.
- Test database restore and VM recovery. Record the tested steps.
- Test that the service restarts after a container failure.

**Acceptance:** A tested restore recovers ThingsBoard data. The recovery procedure is documented and repeatable.

## Phase 5 — Optional Kubernetes

**Categories to unlock (optional):** `k8s` and `autoscaling` (with Horizontal Pod Autoscaler).

Start this phase only after Phases 0–4 pass.

**Scope:** Demonstrate the Kubernetes design with `kind` locally or GKE in the cloud.

**Acceptance:** A failed pod is replaced and the platform recovers. Keep this phase optional; do not let it block the Compose deployment.

## Test approach

- Run fast configuration and service checks through Make targets.
- Test component behavior before testing the whole data path.
- Test the data path with a unique sample and verify the stored result.
- Keep tests safe to repeat. Do not remove persistent user data to prepare a test.
- Report exactly which checks passed. A passing check covers only the behavior it tests.

## References

- [ThingsBoard CE Docker installation](https://thingsboard.io/docs/installation/docker/): initialize the database before starting ThingsBoard; the installer supports demo data and demo login credentials.
- [ThingsBoard CE demo account](https://thingsboard.io/docs/installation/demo-account/): documents demo users and devices.
- [Docker Compose startup order](https://docs.docker.com/compose/how-tos/startup-order): use health checks and `service_healthy` to wait for dependencies.
- [ISTQB Foundation Level Syllabus v4.0.1](https://istqb.org/wp-content/uploads/2024/11/ISTQB_CTFL_Syllabus_v4.0.1.pdf): testing finds defects but cannot prove that defects are absent.
