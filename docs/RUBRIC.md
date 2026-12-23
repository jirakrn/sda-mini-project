# Course Rubric and Category Checklist

This document maps the course sheet `Sec02(2-69)` (Group 7: `Docky`) to the
current repository state. `docs/rubric2.png` is the active reference for this
sheet (6 categories, 3% each). `docs/rubric.png` is the older 15-mark rubric.

Each category (Categories I-VI) counts for 3%. Record only items that are
built, tested, and ready to show during the presentation.

## Category checklist (Sec02(2-69))

### Category I (3%)

| Item | Status | Current evidence | Action needed to check the box |
|---|---|---|---|
| `proxmox` | Planned (Phase 2b) | Local laptop edge test passed only | Run `simulator`, Mosquitto, and `scripts/edge_bridge.py` on the PSU Proxmox VM and record screenshots. |
| `docker` | Ready | `compose.yaml` runs PostgreSQL 16 and ThingsBoard CE 4.3.1.9. Edge Mosquitto config lives in `edge/mosquitto.conf` (not part of `compose.yaml`). | Keep the stack working for the demo. |
| `cloud function` | Ready | `functions/main.py` deploys as Cloud Function Gen 2 (`sda-iot-telemetry-ingest`) and passed unit and cloud tests. | Capture the live invocation log during the demo. |
| `Cloud Build/Cloud Run` | Ready (indirect) | Cloud Functions Gen 2 builds with Cloud Build and runs on Cloud Run automatically. | Show the service in Google Cloud Console (`Cloud Run`) if claimed. |
| `vm` | Ready | `terraform/main.tf` created and tested `sda-iot-vm` (`e2-medium`). | Re-deploy for the demo or show Phase 1 and Phase 2 logs. |

### Category II (3%)

| Item | Status | Current evidence | Action needed to check the box |
|---|---|---|---|
| `terraform` | Ready | `terraform/main.tf`, `pipeline.tf`, `variables.tf`, `outputs.tf`, and `.terraform.lock.hcl` passed `plan`, `apply`, and `destroy`. | Keep state and screenshots of `make plan` and `make destroy`. |
| `Dockerfile` | Not used | Project uses official images (`postgres:16`, `thingsboard/tb-node:4.3.1.9`). `edge/mosquitto.conf` targets Mosquitto at the edge. | Optional: add a `Dockerfile` only if the team wants this extra box. |
| `yaml` | Ready | `compose.yaml` defines the local and VM service stack. | None. |
| `git` | Ready | GitHub repository with feature branches and merged PR #1 (`phase-2-pubsub-pipeline`). | Optional: tag the presentation-ready commit. |
| `makefile` | Ready | `Makefile` runs setup, stack, tests, simulator, edge bridge, and Terraform commands. | None. |

### Category III (3%)

| Item | Status | Current evidence | Action needed to check the box |
|---|---|---|---|
| `pub/sub` | Ready | `terraform/pipeline.tf` creates topic `telemetry` and subscription `telemetry-debug`. End-to-end test passed. | Show messages published to `telemetry` during the demo. |
| `k8s` | Not used (Phase 5 optional) | No cluster configured. | Optional: deploy on `kind` or GKE only after Phases 0-4 pass. |
| `autoscaling` | Partial | Cloud Function Gen 2 sets `min_instance_count = 0` and `max_instance_count = 3`. | Optional: add a load test or HPA demo if claimed. |
| `load balancer` | Not used (Phase 3 optional) | No proxy or load balancer configured yet. | Add Nginx reverse proxy or Google Cloud Load Balancing in Phase 3. |

### Category IV (3%)

| Item | Status | Current evidence | Action needed to check the box |
|---|---|---|---|
| `Snapshot` | Planned (Phase 4) | No disk snapshot schedule exists yet. | Add a GCE disk snapshot script or schedule and test VM recovery. |
| `Backup` | Planned (Phase 4) | No automated `pg_dump` upload exists yet. | Add `scripts/backup` to send `pg_dump` to Cloud Storage and test restore. |
| `Monitoring` | Ready (basic) | `IoT Sensor Fleet` dashboard displays live temperature, humidity, and battery. VM and Function write logs and metrics. | Show the live dashboard and Cloud Function logs during the demo. |
| `alert` | Partial | GCP Billing Budget Alert (`GCP - Budget`, 600 THB) is configured in the GCP Billing Console (not Terraform). No ThingsBoard alarm rule is demonstrated yet. | Add a ThingsBoard temperature or battery alarm rule and trigger it in the demo. |
| `IAM` | Ready | Three team accounts use console-assigned project roles: one `Owner`, and two with `Editor`, `Secret Manager Admin`, and `Security Admin`. This is practical for a 3-person project, though broader than production least-privilege. Three custom Terraform service accounts (`sda-iot-vm`, `sda-iot-edge-pub`, `sda-iot-telemetry-fn`) scope workload permissions; the default Compute Engine and App Engine service accounts retain legacy `Editor` and are not used by our Terraform resources. | Capture redacted IAM and Secret Manager screenshots for the slides. |
| `Security` | Partial (Phase 3 code ready) | Secret Manager, IAP-only SSH, OS Login, Shielded VM, IP-restricted firewall (`scripts/configure_access.py`), and merged Phase 3 Nginx TLS proxy (`compose.cloud.yaml`, `proxy/nginx.conf.template`, `tests/functional/test_security.py`) are implemented. | Run the live VM deployment with TLS (`443` and `8883`) and pass `LiveSecurityTest`. |

### Category V (3%)

| Item | Status | Current evidence | Action needed to check the box |
|---|---|---|---|
| `Hybrid Clouds` | Partial (Phase 2b) | Local edge host to Google Cloud pipeline passed end-to-end. | Repeat the test from the PSU Proxmox VM to Google Cloud. |
| `Multiusers` | Partial (Phase 3) | Three Google Cloud team accounts are configured in IAM. | Create and test separate ThingsBoard `Admin` and `Customer` accounts. |
| `IoTs` | Ready | `simulator/` emulates three MQTT devices (`iot-sensor-01` to `iot-sensor-03`) reporting to ThingsBoard. | Run live during the presentation. |
| `multithreading` | Ready | `simulator/runner.py` creates one Python thread per device. `make test-simulator` passed 10 tests. | Point to `simulator/runner.py` and the test output. |
| `parallel programming` | Ready | Multiple device threads generate and send telemetry concurrently. | Run with `--devices 3` or more during the demo. |
| `FinOps` | Ready (basic) | GCP Billing budget alert (600 THB, configured in GCP Billing Console rather than Terraform), `min_instance_count = 0`, and `make destroy` after each test run keep cost low. | Show the billing chart and budget alert screenshot in the slides. |
| `concurrency` | Ready | Simulator sends from concurrent threads; Cloud Function Gen 2 handles multiple Pub/Sub messages concurrently. | Run multiple devices and show logs. |

### Category VI (3%)

| Item | Status | Current evidence | Action needed to check the box |
|---|---|---|---|
| `Other I` | Optional | Google Secret Manager stores database passwords and device tokens. | Explain Secret Manager integration in the slides. |
| `Other II` | Optional | Pixi (`pixi.toml`, `pixi.lock`) locks Python and Terraform tool versions across OSes. | Mention reproducible environment setup. |
| `Other III` | Optional | Locust (`tests/load/locustfile.py`) provides HTTP load smoke testing. | Optional: run `make test-load` for evidence. |

## Remaining priority order

1. **Phase 2b (PSU Proxmox VM):** Completes `proxmox` (Category I) and full `Hybrid Clouds` (Category V).
2. **Phase 3 (Domain, TLS, and user roles):** Completes full `Security` (Category IV), `Multiusers` (Category V), and optional `load balancer` (Category III).
3. **Phase 4 (Backup, snapshot, and alarms):** Completes `Backup`, `Snapshot`, and `alert` (Category IV).
4. **Presentation prep:** Fill project title and link (`https://github.com/jirakrn/sda-mini-project`) in `Sec02(2-69)` row 22. Capture screenshots for each checked item.
