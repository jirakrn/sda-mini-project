# Deployment Plan

The plan has phases. Each phase gives a system that you can show.
If a later phase fails, the earlier phases still work.

## Phase 0 — Local test (laptop)

1. Run `make test-functional`. It starts the local stack, checks web and API access, runs the functional tests, then stops the local containers. It also starts a temporary stack to check database setup, repeat startup, login, and MQTT telemetry storage.
2. Run `make test` to check the normal local stack. It stops its containers after the check.
3. Log in to the normal local stack. Open a dashboard and confirm that the demo data appears.
4. Note: the full stack needs about 4–6 GB of RAM.
   If the laptop is too small, run this phase on a cheap VM instead.
   The compose file is the same.

**Done when:** `make test-functional` passes, and you confirm that the dashboard displays demo data.

## Phase 1 — Terraform and VM deployment

**Status:** Implemented and tested. The VM and related resources were removed
with `make destroy` after the deployment test. No Phase 1 cloud resources are
running now.

Terraform creates a VPC, firewall rules, a static IP address, a service
account, a Secret Manager password, and an e2-medium Compute Engine VM. The VM
installs Docker, clones the selected Git branch, initializes ThingsBoard, and
starts the local Compose services.

To deploy, follow `terraform/README` and `docs/DEVELOPMENT.md`. Review
`make plan` before you run `make deploy`. The default firewall access allows
web and MQTT traffic only from your current public IPv4 address. The optional
`ACCESS_MODE=presentation` setting makes the web port public. It does not make
MQTT public.

The deployment test created and started the VM, verified the web UI and MQTT
listener, and then removed the Terraform-managed resources with `make destroy`.
It did not test HTTPS, MQTT over TLS, backup, restore, or the simulator data
path. The service used HTTP and MQTT without TLS.

**Done when:** Terraform creates the infrastructure, the deployment checks
pass, and `make destroy` removes the test resources.

## Phase 2a — Simulator and message pipeline

**Status:** Implemented. Component tests passed. The simulator, Mosquitto
configuration, MQTT-to-Pub/Sub bridge, Cloud Function, and Pub/Sub Terraform
resources are in the repository. `make test-simulator` passed 10 tests.
`make test-phase2` passed 24 tests.

**Cloud test:** The project recorded a successful end-to-end test from the
simulator through Mosquitto, the bridge, Google Cloud Pub/Sub, the Cloud
Function, and ThingsBoard CE. The dashboard showed telemetry for three devices.
The test used HTTP to reach ThingsBoard. It did not use TLS. See
`docs/IMPLEMENTATION_PLAN.md` for the test record.

The full local message path is not yet tested with a Pub/Sub emulator. Do not
describe the component tests as an emulator end-to-end test.

## Phase 2b — PSU Proxmox edge test

The PSU Proxmox VM is the required edge host. Deploy the simulator, Mosquitto,
and bridge there. Configure the bridge to authenticate to Google Cloud without
putting credentials in the repository. Prefer short-lived credentials where
the PSU environment supports them. Otherwise, document how to deliver and
rotate credentials before use. Do not expose the MQTT broker to the public
internet.

Send a unique test message from the PSU VM. Confirm the value in cloud
ThingsBoard. Record the source VM and test output. This edge-host test is not
yet recorded.

Phase 2 uses HTTP to reach ThingsBoard. Do not send sensitive or production
data until Phase 3 adds HTTPS. The bridge uses authenticated Google Cloud
Pub/Sub access.

## Phase 3 — Edge, domain, security

**Status:** Implemented and verified live on `iot.jirakornsukmee.com` on
2026-12-23.

1. `compose.cloud.yaml` and `proxy/nginx.conf.template` put Nginx in front of
   ThingsBoard, terminating HTTPS (`443`) and MQTT over TLS (`8883`) while
   keeping plain ports bound to `127.0.0.1`.
2. Cloudflare DNS (`DNS only`, gray cloud) points `iot.jirakornsukmee.com`
   to the Terraform static IP. Certbot issues and renews a Let's Encrypt
   certificate automatically.
3. Live checks passed: `test_security.py` passed 7/7 (HTTP-to-HTTPS `301`,
   `HTTP/2 200` valid cert, `Customer` role HTTP `403`), `openssl s_client`
   on port `8883` returned `Verify return code: 0 (ok)`, direct MQTTS (`8883`)
   and Pub/Sub -> Cloud Function Gen 2 -> HTTPS ThingsBoard telemetry both
   stored readings in ThingsBoard.
4. Before leaving the VM online long-term or presenting, change the default
   `sysadmin` and `tenant` passwords.

**Done when:** the platform works at `https://<your-domain>` with a valid TLS certificate and verified role isolation. **Met** for `iot.jirakornsukmee.com`.

## Phase 4 — Recovery

1. Backup: run `pg_dump`. Send the file to Cloud Storage.
   Cloud Scheduler starts this job. Test the restore.
2. Snapshots: make a GCE disk snapshot. Show the VM restore.
3. Failure test: stop the server container.
   Show that the restart policy brings the service back.
   With GKE, show that Kubernetes reschedules the pod.

**Done when:** you have a recovery procedure that you practiced.

## Phase 5 — Kubernetes (optional)

Do this phase only when Phases 0–4 work.

1. Local: run a `kind` cluster that copies the target design.
2. Cloud: use GKE with the official `thingsboard/thingsboard-ce-k8s` scripts.
3. Test: delete a pod during the presentation.
   Show that the system heals and scales while the dashboards run.

## Current Makefile commands

The Makefile is the one place for implemented project commands:

```
make setup             Install the locked Python environment
make deps              Install locked Python dependencies
make up                Start the local stack
make test              Check local services, then stop containers
make test-unit         Run all fast offline unit and config tests
make test-simulator    Run simulator component tests
make test-pipeline     Run Cloud Function, edge bridge, and access unit tests
make test-security     Run TLS config and optional live security tests
make test-recovery     Run backup/restore/alarm unit tests (and optional Docker test)
make test-functional   Run full local Docker stack, API, MQTT, and recovery checks
make simulate          Create IoT devices, build the dashboard, and send telemetry
make setup-alarm       Attach High Temperature (> 35 C) alarm rule and trigger it
make backup            Dump VM PostgreSQL and upload to the Cloud Storage bucket
make backup-local      Dump local PostgreSQL to backups/
make restore-local     Restore local PostgreSQL from BACKUP_FILE=<path>.sql.gz
make gvm-snapshot      Take an on-demand GCE boot-disk snapshot
make test-load         Run a short HTTP smoke test, then stop containers
make test-stress       Run an approved preproduction load test
make edge-up           Start the local edge Mosquitto broker container
make edge-down         Stop the local edge Mosquitto broker container
make edge-bridge       Run the local MQTT-to-Pub/Sub bridge
make logs              Follow ThingsBoard logs
make ps                Show Compose service status
make down              Stop containers and networks
make tf-init           Initialize Terraform providers
make tf-validate       Check Terraform formatting and syntax
make configure-access  Set firewall access to your current IP
make plan              Preview restricted Google Cloud changes
make apply             Apply restricted firewall changes
make deploy            Apply changes and deploy ThingsBoard
ACCESS_MODE=presentation make deploy  Allow public web access for a demo
make deploy-vm         Apply access settings and update ThingsBoard
make sync              Pull latest pushed Git branch on the VM and reload
make rebuild           Pull latest code on the VM and recreate containers
make gvm-up            Start the stopped Google Cloud VM
make gvm-down          Stop the Google Cloud VM without destroying disk or IP
make gvm-status        Show the Google Cloud VM status and external IP
make gvm-ssh           Open an IAP SSH shell on the Google Cloud VM
make gvm-logs          Show container status and recent Nginx/ThingsBoard logs
make demo-guide        Print the ordered screenshot capture checklist
make demo-01-tests     Step 1: run Git log, unit tests, and Terraform validation
make demo-02-cloud-status  Step 2: list cloud VM, Function, Pub/Sub, and IAM
make demo-03-security  Step 3: check HTTPS redirect, headers, MQTTS 8883, and roles
make demo-04-pipeline  Step 4: run live Simulator -> Mosquitto -> Pub/Sub -> Function
make demo-05-alarm     Step 5: configure and trigger High Temperature alarm
make demo-06-recovery  Step 6: create/list GCE disk snapshot and Cloud Storage backup
make demo-07-finops    Step 7: show scale-to-zero config and VM RAM/container stats
make destroy           Remove Terraform-managed Google Cloud resources
```

Phases 0, 1, 2a, and 3 are implemented and verified live. The PSU Proxmox
edge test (Phase 2b) and Phase 4 backup, snapshot, and alarm targets remain
outstanding.
