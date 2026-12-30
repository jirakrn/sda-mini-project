# Course Rubric and Category Checklist

This document maps the course sheet `Sec02(2-69)` (Group 7: `Docky`) to the
verified repository state through Phase 5 (Option B). Each category
(Categories I-VI) counts for 3%. Record only items that are built, tested, and
ready to show during the presentation.

## Category checklist (Sec02(2-69))

### Category I (3%)

| Item | Status | Verified evidence | Action needed for presentation |
|---|---|---|---|
| `proxmox` | Pending live link | PSU Proxmox VE is designed as Secondary Load-Balanced Node 2 (`proxy/nginx-hybrid-lb.conf.template`, `docs/architecture.excalidraw`). | Connect teammate's PSU Proxmox endpoint to the Hybrid LB and capture failover proof. |
| `docker` | Ready | `compose.yaml` runs PostgreSQL 16 and ThingsBoard CE 4.3.1.9. `edge/compose.yaml` and `edge/Dockerfile` containerize Mosquitto and the edge client. | Keep local and cloud stacks working for the demo. |
| `cloud function` | Ready | `functions/main.py` deploys as Cloud Function Gen 2 (`sda-iot-telemetry-ingest`) supporting 7 telemetry metrics. Passed unit and live cloud tests. | Show live invocation logs or `make v2-demo-pubsub` output. |
| `Cloud Build/Cloud Run` | Ready | Cloud Functions Gen 2 builds automatically with Cloud Build and runs on Cloud Run (`min=0`). Verified in GCP Console logs and build history. | Show Cloud Build history and Cloud Run service metrics. |
| `vm` | Ready | `terraform/main.tf` provisions `sda-iot-vm` (`e2-medium`). `terraform-v2/main.tf` provisions Edge Client VM #2 (`sda-iot-client-vm`, `e2-small`), verified sending 1,200 messages with 0 errors on 2026-12-29. | Show GCE VM instances and live dual-client execution. |

### Category II (3%)

| Item | Status | Verified evidence | Action needed for presentation |
|---|---|---|---|
| `terraform` | Ready | `terraform/` (Phase 1-4) and isolated `terraform-v2/` (Phase 5 GKE + Client VM #2 + Cloud Monitoring) both pass `fmt`, `validate`, `plan`, `apply`, and `destroy`. | Show `make tf-validate`, `make v2-tf-validate`, and Terraform state separation. |
| `Dockerfile` | Ready | `edge/Dockerfile` builds a non-root `python:3.13-slim` container for the simulator and batching `edge_bridge.py` with pinned `paho-mqtt==2.1.0`. Verified in `test_phase5_v2.py`. | Point to `edge/Dockerfile` in the slides. |
| `yaml` | Ready | `compose.yaml`, `compose.cloud.yaml`, `edge/compose.yaml`, and 7 Kubernetes manifests in `k8s/` (27 parsed K8s resources). | None. |
| `git` | Ready | GitHub repository (`https://github.com/jirakrn/sda-mini-project`) with feature branches, PR #1, clean commits on `main`, and 8 automated unit test suites. | Tag the final presentation commit (`v2.0-presentation`). |
| `makefile` | Ready | `Makefile` provides one entry point for local tests, Terraform V1/V2, K8s deploy/destroy, alarms, RBAC, backup, snapshot, and ordered `demo-01..07` targets. | None. |

### Category III (3%)

| Item | Status | Verified evidence | Action needed for presentation |
|---|---|---|---|
| `pub/sub` | Ready | `terraform/pipeline.tf` creates topic `telemetry` and `telemetry-debug`. `scripts/edge_bridge.py` supports concurrent batch publishing (`BatchPublisher`) and GCE Metadata Server auth. | Show Pub/Sub messages and `make v2-demo-pubsub` flow. |
| `k8s` | Ready | Option B full ThingsBoard CE 4.3.1.9 microservices deployed and verified live on GKE (`sda-iot-gke`, 2026-12-29): 17 pods Running (`kafka-0`, `postgres-0`, `redis`, `zookeeper-0`, `tb-node-0`, `tb-http-transport`, `tb-mqtt-transport`, `tb-web-ui`, `tb-js-executor`, `tb-router`), 0 restarts. Self-healing verified by deleting a `tb-http-transport` pod during load with `HTTP 200` continuity. | Show `docs/live-gke-topology.excalidraw`, pod self-healing, and live GKE demo if spun up. |
| `autoscaling` | Ready | Three verified layers: (1) Cloud Run `0..3` (up to `10` in demo), (2) Kubernetes HPA (`05-hpa.yaml`, target CPU 60%) verified scaling `tb-mqtt-transport` live `2 -> 4` pods (`85%/60%`), (3) GKE Cluster Autoscaler verified scaling worker nodes live `2 -> 3` (`e2-standard-2`). | Show HPA scaling and Cloud Monitoring CPU spike (`0.62 vCPU`) screenshots. |
| `load balancer` | Ready | Three layers: (1) GCP Network LoadBalancer (`tb-router-lb`) verified live on `34.142.205.169` (`:80` HTTP 200 + `:1883` MQTT), (2) In-cluster Nginx `tb-router` (2 replicas) routing `/api/v1/*`, `/api/*`, `/`, and `:1883`, (3) Phase 3 Nginx TLS proxy (`proxy/nginx.conf.template`) + Hybrid LB template (`proxy/nginx-hybrid-lb.conf.template`, 80% GKE / 20% Proxmox). | Show `tb-router-lb` routing table and Hybrid LB architecture. |

### Category IV (3%)

| Item | Status | Verified evidence | Action needed for presentation |
|---|---|---|---|
| `Snapshot` | Ready | `terraform/recovery.tf` configures a 3-day GCE daily disk snapshot schedule; `make gvm-snapshot` creates on-demand snapshots. Verified in `test_recovery.py` and GCP Console. | Show GCE snapshot schedule screenshot. |
| `Backup` | Ready | `terraform/recovery.tf` creates a private GCS backup bucket (7-day TTL); `scripts/backup` (`make backup`) and `scripts/restore` (`make restore-local`) verified in `test_recovery.py`. | Show `make demo-06-recovery` and GCS bucket evidence. |
| `Monitoring` | Ready | (1) Upgraded ThingsBoard `IoT Sensor Fleet` dashboard showing 7 telemetry metrics (`temperature`, `humidity`, `co2`, `pm25`, `pressure`, `rssi`, `battery`) and 4 device attributes (`location`, `zone`, `model`, `firmware`); (2) Terraform-managed 6-panel Google Cloud Monitoring Dashboard (`terraform-v2/monitoring.tf`) verified live with GKE node/pod CPU, RAM, and Client VM #2 metrics. | Show both ThingsBoard 7-metric dashboard and Cloud Monitoring 6-panel screenshot. |
| `alert` | Ready | (1) ThingsBoard High Temperature (`> 35 C`) CRITICAL alarm (`scripts/setup_alarm.py`, verified live), (2) 3 Terraform-managed Cloud Monitoring Alert Policies (`GKE LB Health Failed`, `GKE Node CPU > 70%`, `Pub/Sub Backlog > 500`) + Global `/healthz` Uptime Check, (3) GCP Billing Budget Alert (`600 THB`). | Show ThingsBoard alarm + Cloud Monitoring Alerting screenshot. |
| `IAM` | Ready | Three team accounts plus 5 custom least-privilege Terraform Service Accounts (`sda-iot-vm`, `sda-iot-edge-pub`, `sda-iot-telemetry-fn`, `sda-iot-v2-gke-node`, `sda-iot-client-vm`). | Show redacted IAM and Secret Manager screenshots. |
| `Security` | Ready | Secret Manager, IAP-only SSH (`35.235.240.0/20`), OS Login, Shielded VMs/GKE nodes, Workload Identity, IP-restricted MQTT firewall, and Phase 3 Nginx TLS 1.3 (`https://iot.jirakornsukmee.com`, HSTS/CSP/rate limits, MQTTS `8883`, `test_security.py` 7/7 live). | Change default ThingsBoard `sysadmin`/`tenant` passwords before final demo. |

### Category V (3%)

| Item | Status | Verified evidence | Action needed for presentation |
|---|---|---|---|
| `Hybrid Clouds` | Partial (Proxmox link pending) | Edge laptop -> Google Cloud Pub/Sub -> Cloud Function -> HTTPS ThingsBoard passed end-to-end; GKE + Hybrid LB template (`80% GCP / 20% Proxmox`) ready. | Complete live Secondary Node 2 failover test with teammate's PSU Proxmox VM. |
| `Multiusers` | Ready | Three GCP IAM accounts plus live ThingsBoard RBAC isolation (`scripts/setup_customers.py`): Admin sees all devices and alarms; Customer `user1@sda.local` sees only `iot-sensor-01` and receives `HTTP 403` on other devices and `POST /api/device`. | Show side-by-side Admin vs User 1 dashboard screenshots. |
| `IoTs` | Ready | `simulator/` emulates concurrent MQTT sensors reporting 7 metrics and 4 server attributes; verified live with 15 devices (1,200 messages, 0 errors) from `sda-iot-client-vm`. | Run live or show verified logs and dashboard. |
| `multithreading` | Ready | `simulator/runner.py` runs one Python thread per device; `scripts/edge_bridge.py` uses `ThreadPoolExecutor` for concurrent Pub/Sub batch publishing. | Point to `simulator/runner.py`, `scripts/edge_bridge.py`, and unit tests. |
| `parallel programming` | Ready | Dual edge clients (Laptop + `sda-iot-client-vm`) plus parallel device threads and concurrent microservice pods (`tb-http-transport`, `tb-mqtt-transport`, `tb-js-executor`). | Show dual-client architecture and live multi-pod logs. |
| `FinOps` | Ready | Budget Alert `600 THB` (Phase 1-4 spend `15.30 THB`), free zonal GKE control plane, Cloud Run `min=0`, `make gvm-down`, and verified full Phase 5 teardown (`24 destroyed`, 0 leaked VMs/LBs/disks on 2026-12-29). | Show budget chart and teardown audit. |
| `concurrency` | Ready | Concurrent simulator threads, `BatchPublisher` worker pool, Cloud Function Gen 2 concurrent invocations, and multi-pod Kubernetes microservices with Kafka/Redis. | Show concurrent HPA scaling results. |

### Category VI (3%)

| Item | Status | Verified evidence | Action needed for presentation |
|---|---|---|---|
| `Other I` | Ready | Google Secret Manager stores PostgreSQL passwords and device tokens (`scripts/sync_device_tokens.py` pipes JSON via stdin). | Highlight in Security slide. |
| `Other II` | Ready | Pixi (`pixi.toml`, `pixi.lock`) locks Python 3.13 and Terraform versions across macOS, Linux, and Windows. | Highlight in IaC & DevOps slide. |
| `Other III` | Ready | Automated 8-suite unit test framework (`make test-unit`), Locust load test (`tests/load/locustfile.py`), and IAP-only SSH zero-public-SSH architecture. | Highlight in Testing & Security slides. |

## Remaining priority order

1. **PSU Proxmox VE Hybrid LB failover:** Connect teammate's PSU Proxmox endpoint to `proxy/nginx-hybrid-lb.conf.template` to complete `proxmox` (Category I) and full `Hybrid Clouds` (Category V).
2. **Presentation day prep:** Change default ThingsBoard `sysadmin`/`tenant` passwords, fill row 22 in `Sec02(2-69)` sheet, and tag the presentation-ready commit (`v2.0-presentation`).
