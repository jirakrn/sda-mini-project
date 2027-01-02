# Live Demo, Load Test, HA Failover, and GCP Monitoring Runbook

This runbook explains how to start the Kubernetes Version 2 (V2) platform,
run dual-client load tests, demonstrate High Availability (HA) by stopping
containers or pods, and view live metrics in Google Cloud Console.

All commands run from the project root directory.

## 1. Start the Platform (GKE V2 + Hybrid LB + 20 Sensors)

Google Kubernetes Engine (GKE) is the primary Kubernetes cluster. A
Load Balancer (LB) distributes incoming network traffic across healthy
servers.

### Step 1.1: Create the GKE cluster, Client VM #2, and Monitoring

```bash
cp -n terraform-v2/terraform.tfvars.example terraform-v2/terraform.tfvars
make v2-tf-init
make v2-apply
```

Wait 5 to 8 minutes for Terraform to create `sda-iot-gke`,
`sda-iot-client-vm`, the 12-panel Cloud Monitoring dashboard, 3 alert
policies, and the backup bucket.

### Step 1.2: Deploy ThingsBoard Microservices (17 Pods + 4 HPAs)

Horizontal Pod Autoscaler (HPA) adds or removes Kubernetes pods when CPU
use crosses a target threshold (60%).

```bash
gcloud container clusters get-credentials sda-iot-gke \
  --zone=asia-southeast1-b \
  --project=sda-iot-240-229-042-098-135

GCP_PROJECT_ID=sda-iot-240-229-042-098-135 make k8s-deploy
make k8s-status
```

Verify that all pods show `1/1 Running` and `service/tb-router-lb` has a
public `EXTERNAL-IP`.

### Step 1.3: Point `https://iot.jirakornsukmee.com` to GKE

Ensure the External Hybrid LB virtual machine (`sda-iot-vm`) is running,
then route HTTPS traffic to the new GKE LoadBalancer IP:

```bash
make gvm-up
LB_IP=$(kubectl -n thingsboard get svc tb-router-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "GKE_LB_IP=$LB_IP"

# Route to GKE with local standby failover:
GKE_LB_IP="$LB_IP" make v2-lb-enable

# Or route 80% GKE / 20% PSU Proxmox with automatic failover (when Proxmox is ready):
# GKE_LB_IP="$LB_IP" PROXMOX_HOST="iot2.jirakornsukmee.com" make v2-lb-enable
```

Verify the routing header:

```bash
curl -sSI https://iot.jirakornsukmee.com/ | grep -iE '^(http/|x-upstream-addr)'
```

Expected output shows `HTTP/2 200` and `x-upstream-addr: <LB_IP>:80`.

### Step 1.4: Sync 20 Sensors, RBAC, and Alarm Rules

```bash
make v2-demo-pubsub
TB_BASE_URL=https://iot.jirakornsukmee.com make setup-customers
TB_BASE_URL=https://iot.jirakornsukmee.com make setup-alarm
```

## 2. Run Dual-Client Load Tests

Open three terminal tabs in the project root to send 150 to 220
messages/sec from both edge clients and trigger all three auto-scaling
layers.

### Tab 1: Watch Kubernetes HPA Live

```bash
kubectl -n thingsboard get hpa -w
```

Watch the `TARGETS` column cross `60%` and the `REPLICAS` column grow
(`tb-http-transport`: `2 -> 6`, `tb-mqtt-transport`: `2 -> 4`).

### Tab 2: Run Edge Client #1 on Laptop (10 Sensors / 0.2s)

```bash
make edge-up
GCP_PROJECT_ID=sda-iot-240-229-042-098-135 EDGE_BRIDGE_BATCH_SIZE=25 make edge-bridge &
BRIDGE_PID=$!
sleep 2
TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \
  pixi run --locked python -m simulator --devices 10 --interval 0.2 --count 600 --payload-format raw
kill $BRIDGE_PID 2>/dev/null || true
```

### Tab 3: Run Edge Client #2 on GCE VM (`sda-iot-client-vm`, 20 Sensors / 0.2s)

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

### Optional: Trigger MQTT Transport HPA (`2 -> 4` Pods) Directly

```bash
LB_IP=$(kubectl -n thingsboard get svc tb-router-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
TB_BASE_URL=https://iot.jirakornsukmee.com MQTT_HOST="$LB_IP" MQTT_PORT=1883 \
  pixi run --locked python -m simulator --devices 15 --interval 0.1 --count 900
```

### Optional: Measure HTTP Requests/sec (RPS) and p95 Latency with Locust

```bash
pixi run --locked locust -f tests/load/locustfile.py --headless \
  -H https://iot.jirakornsukmee.com -u 50 -r 5 -t 1m --only-summary
```

## 3. High Availability (HA) and Failover Tests

High Availability (HA) means the platform continues to serve requests
when a container, pod, or primary server stops.

### Test A: Kill a Stateless Microservice Pod Under Load (Zero-Downtime Self-Healing)

Delete one `tb-http-transport` pod while traffic is running:

```bash
TARGET_POD=$(kubectl -n thingsboard get pods -l app=tb-http-transport -o jsonpath='{.items[0].metadata.name}')
echo "Deleting pod: $TARGET_POD"
kubectl -n thingsboard delete pod "$TARGET_POD" --wait=false

# Verify the platform stays online during deletion:
curl -sSI https://iot.jirakornsukmee.com/ | head -n 5

# Watch Kubernetes create a replacement pod with a new 5-character suffix:
kubectl -n thingsboard get pods -l app=tb-http-transport -w
```

Expected result:
- `curl` returns `HTTP/2 200` with zero downtime.
- Kubernetes marks the old pod `Terminating` and starts a new pod
  (`tb-http-transport-<hash>-<new5>`) to `1/1 Running` automatically.

### Test B: Kill the Database Container or Pod (Data Persistence Recovery)

On GKE (StatefulSet with 10 GiB Persistent Volume Claim):

```bash
kubectl -n thingsboard delete pod postgres-0 --wait=false
kubectl -n thingsboard get pod postgres-0 -w
```

Kubernetes restarts `postgres-0` and re-attaches the same 10 GiB disk.
All 20 devices and historical telemetry remain intact.

On a Docker Compose host (local laptop or PSU Proxmox Node 2):

```bash
PG_CID=$(docker compose ps -q postgres)
docker kill -s SIGKILL "$PG_CID"
sleep 5
docker compose ps
```

Docker `restart: unless-stopped` restarts PostgreSQL automatically.

### Test C: Simulate Primary GKE Outage (Hybrid Failover to Secondary Node)

Scale the GKE entry router (`tb-router`) to `0` replicas to simulate a
full primary outage:

```bash
# 1) Stop all GKE router pods
kubectl -n thingsboard scale deployment tb-router --replicas=0

# 2) Send requests to the public domain (Nginx fails over automatically)
curl -sSI https://iot.jirakornsukmee.com/ | grep -iE '^(http/|x-upstream-addr)'

# 3) Restore GKE router pods to 2 replicas
kubectl -n thingsboard scale deployment tb-router --replicas=2
kubectl -n thingsboard rollout status deployment/tb-router
```

Expected result:
- Nginx detects failed health checks (`max_fails=3 fail_timeout=15s`) and
  routes traffic to the backup upstream (`Proxmox` or local standby) with
  `HTTP/2 200`.
- When `tb-router` returns to `2/2 Running`, Nginx automatically resumes
  routing to GKE.

### Recovery Procedures After Failure or Data Loss

1. **Recover a stuck Kubernetes deployment (Microservices):**
   ```bash
   kubectl -n thingsboard rollout restart deployment/tb-http-transport
   kubectl -n thingsboard rollout status deployment/tb-http-transport --timeout=180s
   ```

2. **Recover GKE PostgreSQL from Cloud Storage backup (`.sql.gz`):**
   ```bash
   # List available backups in the private GCS bucket
   BUCKET="sda-iot-240-229-042-098-135-sda-iot-v2-backups"
   gcloud storage ls "gs://${BUCKET}/"

   # Download the latest dump and verify gzip integrity
   mkdir -p backups
   LATEST_OBJ=$(gcloud storage ls "gs://${BUCKET}/thingsboard-gke-*.sql.gz" | sort | tail -n 1)
   gcloud storage cp "${LATEST_OBJ}" backups/latest-gke.sql.gz
   gzip -t backups/latest-gke.sql.gz

   # Scale down tb-node, restore PostgreSQL, then scale tb-node back up
   kubectl -n thingsboard scale statefulset tb-node --replicas=0
   gunzip -c backups/latest-gke.sql.gz | kubectl -n thingsboard exec -i postgres-0 -- \
     psql -U postgres -d thingsboard
   kubectl -n thingsboard scale statefulset tb-node --replicas=1
   kubectl -n thingsboard rollout status statefulset/tb-node --timeout=300s
   ```

3. **Recover local or Proxmox Docker Compose database from backup:**
   ```bash
   BACKUP_FILE=backups/<file>.sql.gz make restore-local
   ```

4. **Recover `sda-iot-vm` from a GCE Disk Snapshot:**
   ```bash
   # List available snapshots
   gcloud compute snapshots list --project=sda-iot-240-229-042-098-135

   # Create a recovery disk from a snapshot
   gcloud compute disks create sda-iot-vm-recovered \
     --project=sda-iot-240-229-042-098-135 \
     --zone=asia-southeast1-b \
     --source-snapshot=<SNAPSHOT_NAME>
   ```

5. **Recover a lost GKE cluster from Infrastructure as Code:**
   Run `make v2-apply`, `make k8s-deploy`, `make v2-lb-enable`, and
   restore the latest database backup from step 2.

## 4. How to View Live Metrics in Google Cloud Console

Open Google Cloud Console and select project `sda-iot-240-229-042-098-135`.

### 4.1 Cloud Monitoring 12-Panel Dashboard (Primary View)

Print the direct dashboard URL from Terraform:

```bash
pixi run --locked terraform -chdir=terraform-v2 output monitoring_dashboard_url
```

Or navigate to **Monitoring -> Dashboards -> SDA Hybrid IoT Platform — Live Traffic, Auto-Scaling & GKE Capacity**.
Set the time window to **Last 30 minutes** and enable **Auto-refresh**.

How to read the 12 panels:

| Panel | Metric | What to show during demo |
|---|---|---|
| 1 | IoT Traffic In (Pub/Sub msg/s) | Blue line spikes to ~220 msg/s when both clients run. |
| 2 | Server Throughput (HTTP req/s) | Blue area shows `HTTP 2xx OK` (~175 req/s) reaching GKE. |
| 3 | Scale Layer 1 — Cloud Run (0 -> 10) | Blue bars show active Cloud Run instances scaling from 0 to 10. |
| 4 | Scale Layer 2 — HPA Active Pods | Line steps up when HPA scales `tb-http-transport` (`2 -> 6`). |
| 5 | HPA Trigger — Pod CPU Ratio | Red dashed line marks `0.60` (60% CPU). Crossing it triggers Panel 4. |
| 6 | Scale Layer 3 — GKE Worker Nodes | Shows 3 colored lines when Cluster Autoscaler scales to 3 nodes. |
| 7 | Server Latency (p50 & p95 ms) | Shows median (p50) and tail (p95) response time under load. |
| 8 | Queue Backlog (Pub/Sub) | Shows queued messages absorbing bursts and draining back to 0. |
| 9–11 | Individual Pod CPU / Network / RAM | Displays each pod name (`kafka-0`, `postgres-0`, `tb-http-...`). After Test A, the old pod line ends and the new pod name appears. |
| 12 | Edge Client VM #2 CPU % | Confirms `sda-iot-client-vm` is actively generating load. |

### 4.2 Cloud Monitoring Alerting & Uptime Checks

Navigate to **Monitoring -> Alerting**:
- **Policies (3 enabled, managed by `terraform-v2`):**
  1. `SDA Alert — GKE LoadBalancer Health Check Failed` (`/healthz` uptime check)
  2. `SDA Alert — GKE Worker Node CPU > 70%`
  3. `SDA Alert — Pub/Sub Telemetry Backlog > 500`
- During heavy load or Test C, active incidents appear under **Alerts**.

### 4.3 Cloud Run Autoscaling

Navigate to **Cloud Run -> Services -> `sda-iot-telemetry-ingest` -> Metrics**:
- Show **Container instance count** climbing from `0` to `10` during load and returning to `0` after the load stops.

### 4.4 GKE Cluster, Workloads, and Compute Engine VMs

- **Kubernetes Engine -> Clusters -> `sda-iot-gke`:** Shows `100% healthy`, Zonal control plane (`0.00 THB/month`), and `2 -> 3` auto-scaled nodes.
- **Kubernetes Engine -> Workloads:** Shows all 17 running pods and 4 HPAs.
- **Compute Engine -> VM instances:** Shows 5 running VMs (`3 GKE worker nodes + sda-iot-client-vm + sda-iot-vm`).

### 4.5 Cloud Storage Backups

Run a live GKE database backup:

```bash
make k8s-backup
```

Navigate to **Cloud Storage -> Buckets -> `sda-iot-240-229-042-098-135-sda-iot-v2-backups`** to show the compressed `.sql.gz` dump (7-day retention policy).

## 5. Shut Down Resources After Demo (FinOps Cost Control)

Run a final backup before teardown, then choose an option:

```bash
make k8s-backup
```

### Option A: Maximum Savings (0 THB Idle Cost)

```bash
make edge-down
make v2-lb-restore
make gvm-down
make k8s-destroy
make v2-destroy
```

### Option B: Destroy GKE Only (Keep `https://iot.jirakornsukmee.com` Online on `sda-iot-vm`)

```bash
make edge-down
make v2-lb-restore
make k8s-destroy
make v2-destroy
```
