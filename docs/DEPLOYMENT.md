# Deployment, Load Testing, and Teardown Guide

This plan builds the platform in phases. Each phase gives a working system.
Phase 5 (Architecture V2) runs ThingsBoard Community Edition (CE) 4.3.1.9 as
microservices on Google Kubernetes Engine (GKE) behind an External Transport
Layer Security (TLS) 1.3 Hybrid Load Balancer (`https://iot.jirakornsukmee.com`).

## Phase 0 — Local stack (laptop)

1. Run `make setup` to install the locked Python 3.13 and Terraform tools.
2. Run `make test-unit` to run all 8 fast offline unit test suites.
3. Run `make test-functional` to verify Docker Compose startup, REST API, MQTT
   telemetry storage, and container crash recovery.
4. Note: the local stack needs about 4 to 6 GB of RAM.

**Status:** Implemented and verified.

## Phase 1 — Terraform V1 and Cloud VM

Terraform (`terraform/`) creates `sda-iot-vpc`, IP-restricted firewall rules, a
reserved static IPv4 address (`136.85.81.72`), three least-privilege Service
Accounts, Google Secret Manager secrets, and `sda-iot-vm` (`e2-medium` in
`asia-southeast1-b`).

**Status:** Implemented and verified live.

## Phase 2 — Edge simulator and Pub/Sub pipeline

The simulator (`simulator/`) runs one thread per sensor and publishes 7
telemetry metrics and 4 device attributes to Mosquitto (`127.0.0.1:1884`).
`scripts/edge_bridge.py` batches 25 messages per request (`BatchPublisher`) and
publishes them to Google Cloud Pub/Sub (`telemetry`). Cloud Function Gen 2
(`sda-iot-telemetry-ingest`) validates payloads, reads tokens from Secret
Manager, and forwards telemetry over HTTPS.

**Status:** Implemented and verified live.

## Phase 3 — TLS 1.3 domain and Multi-User RBAC

`compose.cloud.yaml` and `proxy/nginx.conf.template` terminate HTTPS (`443`)
and MQTT over TLS (`8883`) on `https://iot.jirakornsukmee.com` with Let's
Encrypt certificates. `make setup-customers` isolates Tenant Admin (views all
devices and alarms) from Customer User 1 (`user1@sda.local`, views only
`iot-sensor-01` and receives `HTTP 403` on other devices).

**Status:** Implemented and verified live.

## Phase 4 — Backups, snapshots, and alarms

`terraform/recovery.tf` and `terraform-v2/main.tf` create private Cloud Storage
backup buckets with a 7-day lifecycle rule and a 3-day GCE daily disk snapshot
schedule. `make backup` dumps the V1 VM database, `make k8s-backup` dumps the
GKE `postgres-0` StatefulSet database (`23.41 MiB` verified), `make gvm-snapshot`
takes an on-demand disk snapshot, and `make setup-alarm` triggers the High
Temperature (`> 35 C`) CRITICAL alarm.

**Status:** Implemented and verified live.

## Phase 5 — GKE Kubernetes microservices, Dual Edge Clients, and Hybrid LB (V2)

**Status:** Implemented and verified live on `https://iot.jirakornsukmee.com` -> GKE.

### 5.1 Start the GKE cluster and HTTPS Hybrid Load Balancer

Run these commands from the project root:

```bash
# 1. Provision GKE cluster, Edge Client VM #2, 12-panel Monitoring, and V2 GCS bucket
cp -n terraform-v2/terraform.tfvars.example terraform-v2/terraform.tfvars
make v2-tf-init
make v2-apply

# 2. Configure kubectl credentials for sda-iot-gke
gcloud container clusters get-credentials sda-iot-gke \
  --zone=asia-southeast1-b \
  --project=sda-iot-240-229-042-098-135

# 3. Deploy ThingsBoard CE microservices (17 pods, 4 HPAs, Network LB)
GCP_PROJECT_ID=sda-iot-240-229-042-098-135 make k8s-deploy
make k8s-status

# 4. Route https://iot.jirakornsukmee.com (TLS 1.3 Hybrid LB) to GKE
make v2-lb-enable
```

To add the PSU Proxmox VE secondary node (80% GKE / 20% Proxmox weighted split
with automatic failover), run:

```bash
PROXMOX_HOST=<PROXMOX_VM_IP> make v2-lb-enable
```

### 5.2 Run Dual-Client Load Tests (Laptop + Cloud Client VM #2)

1. **Terminal 1 (Watch HPA scaling):**
   ```bash
   kubectl -n thingsboard get hpa -w
   ```
2. **Terminal 2 (Client #1 — Local Laptop, 50 msg/s):**
   ```bash
   make edge-up
   GCP_PROJECT_ID=sda-iot-240-229-042-098-135 EDGE_BRIDGE_BATCH_SIZE=25 make edge-bridge &
   BRIDGE_PID=$!
   sleep 2
   TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \
     pixi run --locked python -m simulator --devices 10 --interval 0.2 --count 600 --payload-format raw
   kill $BRIDGE_PID 2>/dev/null || true
   ```
3. **Terminal 3 (Client #2 — GCE `sda-iot-client-vm`, 100 msg/s):**
   ```bash
   gcloud compute ssh sda-iot-client-vm \
     --project=sda-iot-240-229-042-098-135 \
     --zone=asia-southeast1-b \
     --tunnel-through-iap \
     --command='set -euo pipefail
   export PATH="$HOME/.pixi/bin:/usr/local/bin:$PATH"
   if ! command -v pixi >/dev/null 2>&1; then curl -fsSL https://pixi.sh/install.sh | sh; fi
   export PATH="$HOME/.pixi/bin:/usr/local/bin:$PATH"
   sudo chown -R "$(id -un)" /opt/sda-mini-project
   cd /opt/sda-mini-project
   sudo make edge-up
   pixi install --locked
   GCP_PROJECT_ID=sda-iot-240-229-042-098-135 USE_GCE_METADATA=true EDGE_BRIDGE_BATCH_SIZE=25 \
     pixi run --locked python scripts/edge_bridge.py &
   BRIDGE_PID=$!
   sleep 2
   TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \
     pixi run --locked python -m simulator --devices 20 --interval 0.2 --count 600 --payload-format raw
   kill $BRIDGE_PID 2>/dev/null || true'
   ```
4. **Measure HTTP RPS capacity and latency with Locust:**
   ```bash
   pixi run --locked locust -f tests/load/locustfile.py --headless \
     -H https://iot.jirakornsukmee.com -u 50 -r 5 -t 1m --only-summary
   ```
5. **Verify Pod Self-Healing (delete one pod during active traffic):**
   Note: Deployment pod names end with a random 5-character suffix (for example,
   `tb-http-transport-58959df9bc-qb4fj`). Deleting one pod leaves sibling pods
   serving `HTTP 200` while Kubernetes creates a replacement pod with a new
   suffix. StatefulSet pods (`postgres-0`, `kafka-0`, `zookeeper-0`,
   `tb-node-0`) keep fixed ordinal names.
   ```bash
   TARGET_POD=$(kubectl -n thingsboard get pods -l app=tb-http-transport -o jsonpath='{.items[0].metadata.name}')
   kubectl -n thingsboard delete pod "$TARGET_POD" --wait=false
   curl -sSI https://iot.jirakornsukmee.com/ | head -n 5
   kubectl -n thingsboard get pods -l app=tb-http-transport -w
   ```

### 5.3 FinOps Shutdown Procedure (Save Google Cloud Credits)

GKE worker nodes (`e2-standard-2` x 2..3) and the GCP Network LoadBalancer incur
hourly charges while active. Always tear down temporary Phase 5 resources after
testing or presenting:

```bash
# Optional: save a compressed PostgreSQL dump from GKE first
make k8s-backup

# 1. Stop local laptop edge broker
make edge-down

# 2. Restore sda-iot-vm Nginx back to its local V1 ThingsBoard container
make v2-lb-restore

# 3. Stop sda-iot-vm (skip this line if you want https://iot.jirakornsukmee.com to stay online in V1 mode)
make gvm-down

# 4. Delete Kubernetes LoadBalancer and pods (removes GCP forwarding rules cleanly)
make k8s-destroy

# 5. Destroy GKE cluster, Client VM #2, and temporary V2 resources
make v2-destroy
```

Note: Because `https://iot.jirakornsukmee.com` points to the reserved static IP
of `sda-iot-vm` (`136.85.81.72`), you never need to edit DNS when GKE gets a new
LoadBalancer IP on the next `make k8s-deploy`. Running `make v2-lb-enable`
discovers the new GKE IP and updates Nginx automatically.

## Makefile Command Reference

```
# Local development and testing
make setup             Install the locked Python and Terraform environment
make up                Start local ThingsBoard + PostgreSQL stack
make down              Stop local containers
make check             Verify local DB schema, Web UI, MQTT, and REST API
make test-unit         Run all 8 offline unit and configuration test suites
make test-functional   Run full local Docker, API, MQTT, and recovery tests
make test-load         Run a 10-second Locust HTTP smoke test
make simulate          Provision devices, dashboard, and send MQTT telemetry
make setup-alarm       Attach High Temperature (> 35 C) alarm rule and trigger it
make setup-customers   Create Customer User 1 and verify HTTP 403 isolation
make edge-up           Start local edge Mosquitto broker (127.0.0.1:1884)
make edge-down         Stop local edge Mosquitto broker
make edge-bridge       Run batching MQTT-to-Pub/Sub bridge

# Phase 5 (V2) GKE Kubernetes, Hybrid LB, Dual Clients, and FinOps Teardown
make v2-tf-init        Initialize isolated Terraform V2 providers
make v2-tf-validate    Check Terraform V2 formatting and syntax
make v2-plan           Preview GKE, Client VM #2, Monitoring, and V2 GCS changes
make v2-apply          Provision GKE, Client VM #2, 12-panel Monitoring, and GCS
make k8s-deploy        Deploy ThingsBoard CE microservices, 4 HPAs, and LB to GKE
make k8s-status        Show GKE pods, HPAs, and tb-router-lb EXTERNAL-IP
make k8s-backup        Dump GKE PostgreSQL (.sql.gz) to private V2 GCS bucket
make v2-lb-enable      Route https://iot.jirakornsukmee.com (TLS 1.3 LB) to GKE
make v2-lb-restore     Restore https://iot.jirakornsukmee.com back to V1 VM stack
make v2-demo-pubsub    Point Cloud Function directly to GKE HTTP LoadBalancer IP
make v2-demo-restore   Restore Cloud Function back to https://iot.jirakornsukmee.com
make client-vm-up      Start sda-iot-client-vm
make client-vm-down    Stop sda-iot-client-vm
make client-vm-status  Show sda-iot-client-vm status and IP
make client-vm-ssh     Open IAP SSH shell on sda-iot-client-vm
make k8s-destroy       Remove all Kubernetes workloads and GKE LoadBalancer
make v2-destroy        Destroy all Terraform V2 cloud resources

# Phase 1-4 (V1) Single-VM management and recovery
make tf-init           Initialize Terraform V1 providers
make tf-validate       Check Terraform V1 formatting and syntax
make plan / apply      Preview or apply V1 Google Cloud changes
make deploy            Apply V1 Terraform and deploy ThingsBoard to sda-iot-vm
make gvm-up / gvm-down Start or stop sda-iot-vm (FinOps cost control)
make gvm-status        Show sda-iot-vm status and static IP (136.85.81.72)
make gvm-ssh           Open IAP SSH shell on sda-iot-vm
make backup            Dump sda-iot-vm PostgreSQL to V1 Cloud Storage bucket
make backup-local      Dump local PostgreSQL to backups/
make restore-local     Restore local PostgreSQL from BACKUP_FILE=<path>.sql.gz
make gvm-snapshot      Create an on-demand GCE boot-disk snapshot
make demo-guide        Print ordered V1 demo screenshot instructions
```
