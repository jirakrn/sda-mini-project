# Phase 5 Plan: Dual Edge Clients, Multi-Layer Load Balancing, and Kubernetes Auto Scaling (V2)

This document defines the Architecture V2 upgrade plan for the SDA Hybrid IoT
Platform. The system diagram is in `docs/architecture-v2-k8s.excalidraw`.

Phase 5 is a planned expansion. It does not replace the verified Phase 0-4
system until all Phase 5 acceptance checks pass.

## 1. Goals

The current platform runs on one Google Compute Engine (GCE) virtual machine
(VM) with Docker Compose and one Cloud Function Gen 2. Phase 5 extends the
architecture with four capabilities:

1. **Dual edge clients.** Add a second GCE VM (`sda-iot-client-vm`) that runs
   the same edge stack as the local laptop. Both clients send telemetry at the
   same time to generate real load on the cloud server.
2. **Multi-layer load balancing.** Add load balancing beyond Cloud Run. Use an
   External Load Balancer across hybrid servers (Google Cloud and PSU Proxmox
   VE) and a Kubernetes (K8s) Service Load Balancer inside the cluster.
3. **Kubernetes and auto scaling.** Deploy stateless gateway workloads and
   ThingsBoard CE on Kubernetes with Horizontal Pod Autoscaler (HPA) and
   automatic pod recovery (self-healing).
4. **Unified data pipeline.** Route all IoT telemetry from both clients through
   the same Pub/Sub pipeline without a direct bypass path.

## 2. End-to-End Request Flow

All telemetry and web traffic follow one clear path from edge clients to the
database.

1. **Dual edge clients (Load sources).**
   - **Client #1 (Local laptop)** runs `simulator/`, Mosquitto (`:1884`), and
     `scripts/edge_bridge.py`.
   - **Client #2 (GCE Client VM `sda-iot-client-vm`)** runs the same simulator,
     Mosquitto, and `edge_bridge.py` as a managed service.
   - Both clients publish validated JSON payloads to Google Cloud Pub/Sub over
     HTTPS.
2. **Step 1 — Cloud Pub/Sub (`topic: telemetry`).**
   - Pub/Sub queues telemetry messages from both clients. It absorbs traffic
     bursts so no messages drop during load spikes.
3. **Step 2 — Cloud Function Gen 2 (Cloud Run).**
   - Eventarc triggers the function when messages arrive in Pub/Sub.
   - The function validates the 7 telemetry fields, reads device tokens from
     Secret Manager, and sends `HTTPS POST /api/v1/{token}/telemetry` to
     `https://iot.jirakornsukmee.com`.
   - **Auto Scaling Layer 1:** Cloud Run scales function instances from `0` to
     `10` based on message volume. It scales back to `0` when idle.
4. **Step 3 — External Load Balancer (Load Balancing Layer 1).**
   - The External Load Balancer (Google Cloud Load Balancing or Nginx HA LB)
     terminates TLS 1.3 (`HTTPS :443`) for both Cloud Function telemetry and
     browser users (Admin and Customer User 1).
   - It runs active health checks and distributes traffic across hybrid cloud
     backends: **80%** to the Primary Kubernetes Cluster on Google Cloud and
     **20% / Failover** to the Secondary PSU Proxmox VE node.
5. **Step 4 — Kubernetes Ingress and Service Load Balancer (Layer 2).**
   - Inside Kubernetes, the Ingress Controller and ClusterIP Service distribute
     requests round-robin across all healthy gateway pods.
   - Readiness probes remove failing or starting pods from rotation.
6. **Step 5 — Auto-Scaled Stateless Gateway Pods (`Pod #1` .. `Pod #6`).**
   - Stateless pods accept incoming HTTP telemetry and API requests. Because
     they hold no local session or database state, Kubernetes can run many
     replicas safely in parallel.
   - **Auto Scaling Layer 2 (HPA):** The Horizontal Pod Autoscaler reads pod
     CPU metrics from `metrics-server`. It does not handle user requests
     directly. When average pod CPU exceeds **60%**, HPA scales the deployment
     from **2** to **6** pods. After 5 minutes of low load, HPA scales back
     down to **2** pods.
   - **Auto Scaling Layer 3 (Node scaling):** Cluster Autoscaler or Managed
     Instance Group (MIG) adds worker nodes (`1` to `3`) if pending pods exceed
     node capacity.
7. **Step 6 — ThingsBoard CE Core.**
   - ThingsBoard processes telemetry, runs the Rule Engine (including the High
     Temperature `> 35 C` alarm), enforces Admin and Customer role isolation
     (RBAC), and updates real-time dashboards.
   - Kubernetes restarts and reschedules the pod automatically if it crashes
     (self-healing).
8. **Step 7 — Shared Data Tier (`PostgreSQL 16 + Redis`) and Recovery.**
   - All Kubernetes pods read from and write to one shared PostgreSQL 16
     database on a private VPC network.
   - Automated `pg_dump` backups upload to the private Cloud Storage bucket,
     and GCE daily disk snapshots protect the storage disk.

## 3. Load Balancing vs. Auto Scaling Roles

| Capability | Layer | Component | Responsibility |
|---|---|---|---|
| **Load Balancing** | Layer 1 (External) | GCP Cloud LB / Nginx HA LB | Terminate TLS 1.3, run health checks, split and fail over traffic between GCP K8s (80%) and PSU Proxmox (20%). |
| **Load Balancing** | Layer 2 (In-Cluster) | K8s Ingress + Service LB | Distribute incoming requests round-robin across active pods (`Pod #1..N`) and skip unhealthy pods. |
| **Load Balancing** | Layer 3 (Event Queue) | Cloud Pub/Sub | Buffer bursts and fan out events to serverless instances. |
| **Auto Scaling** | Layer 1 (Serverless) | Cloud Function Gen 2 / Cloud Run | Scale `0 -> 10` instances on Pub/Sub bursts; scale to zero when idle. |
| **Auto Scaling** | Layer 2 (Pod Level) | Kubernetes HPA (`metrics-server`) | Watch pod CPU; scale stateless pods `2 -> 6` when CPU exceeds 60%. |
| **Auto Scaling** | Layer 3 (Node Level) | GKE Cluster Autoscaler / MIG | Add worker nodes `1 -> 3` when pod requests exceed available node capacity. |

## 4. Load Targets and Bottlenecks to Unlock

Message rate follows the formula:

```
messages per second (msg/s) = devices / interval_seconds
```

### Target Load for Live Demo (~150 msg/s Combined)

- **Client #1 (Local laptop):** `--devices 10 --interval 0.2` produces **50 msg/s**.
- **Client #2 (GCE Client VM):** `--devices 20 --interval 0.2` produces **100 msg/s**.
- **Combined sustained load:** **~150 msg/s** for **2 to 3 minutes**.

Expected scaling behavior at 150 msg/s:

| Target | Configuration | Trigger Rate | Expected Behavior |
|---|---|---|---|
| Cloud Function Gen 2 | `256M`, `min=0`, `max=10` | 30-60 msg/s (partial), 120-180 msg/s (peak) | Scales `0 -> 4 -> 10` instances within 30-60 seconds. |
| K8s HPA Gateway Pods | `min=2`, `max=6`, `requests.cpu=100m`, target `60%` | 80-120 msg/s (start), 150-250 msg/s (peak) | Scales `2 -> 4 -> 6` pods within 1-3 minutes. |
| K8s Worker Nodes | `1 -> 3` nodes | Pod #5-#6 pending on Node #1 | Adds Node #2 within 2-4 minutes. |

### Four Current Bottlenecks That Must Be Fixed First

1. **Synchronous bridge (`scripts/edge_bridge.py`).** The current bridge sends
   one Pub/Sub HTTP request at a time (`~10-15 msg/s` limit from Thailand).
   Add a `ThreadPoolExecutor` (10-20 workers) or Pub/Sub batch publishing
   (20-50 messages per POST) to reach `200-500 msg/s`.
2. **Function instance cap (`terraform/pipeline.tf`).** `max_instance_count` is
   currently `3` (`~50-60 msg/s` cap). Increase `max_instance_count` to `10` so
   downstream load reaches Kubernetes.
3. **Secret Manager device tokens (`TB_DEVICE_TOKENS`).** `functions/main.py`
   drops any device whose token is missing from Secret Manager. Provision and
   sync tokens for all load-test devices (`iot-sensor-01` through
   `iot-sensor-20`) before running the load test.
4. **Gateway pod CPU profile.** A bare Nginx container uses very little CPU and
   needs `500+ req/s` to cross 60% CPU. Use a lightweight Python Stateless
   Telemetry Gateway pod (`requests.cpu: 100m`) or ThingsBoard
   `tb-http-transport` (`requests.cpu: 250m`) so `100-150 msg/s` triggers HPA
   reliably.

## 5. Kubernetes Architecture Options and FinOps Estimate

The project budget alert is **600 THB** (actual spend through Phase 4 is
**15.30 THB**). Both options fit inside the remaining budget if the cluster is
created for testing and presentation and destroyed afterward.

### Option A — Practical Hybrid K8s (Recommended)

- **Cluster:** GKE Standard/Autopilot or K3s on GCE VMs.
- **Workloads:** Stateless Python Telemetry/API Gateway Deployment (`HPA: 2 -> 6`)
  in front of ThingsBoard CE Core Deployment (self-healing) backed by shared
  PostgreSQL 16.
- **Pros:** Low RAM footprint, fast setup, avoids ThingsBoard CE monolith cache
  conflicts, and shows reliable HPA scaling during a live demo.
- **Estimated demo cost (3-4 hours):** ~15-30 THB, then destroy or stop.

### Option B — Full ThingsBoard Microservices on GKE

- **Cluster:** GKE Standard (2-3 x `e2-standard-2` nodes) using official
  `thingsboard/thingsboard-ce-k8s` manifests.
- **Workloads:** Separate `tb-http-transport`, `tb-mqtt-transport`, `tb-web-ui`,
  `tb-core`, `tb-rule-engine`, Kafka, Redis, and PostgreSQL. Attach HPA to the
  transport and web UI deployments.
- **Pros:** Matches full production microservice architecture.
- **Trade-off:** Higher RAM usage (`8-12 GB`) and longer setup time.
- **Estimated demo cost (3-4 hours):** ~40-60 THB, then destroy immediately.

## 6. Phased Implementation Plan

> **Terraform state rule:** Do not modify or overwrite the existing live
> `terraform/terraform.tfstate` held by the project lead. Place Phase 5
> infrastructure code in isolated files or a separate Terraform directory (such
> as `terraform-v2/` and `k8s/`) until the team merges the state.

### Phase 5.1 — Unlock Pipeline Throughput and Add Client VM #2

- Upgrade `scripts/edge_bridge.py` with batch publishing or worker threads and
  add unit tests.
- Raise Cloud Function `max_instance_count` from `3` to `10`.
- Add Terraform config for `sda-iot-client-vm` (`e2-small`, `asia-southeast1-b`)
  with Docker, Pixi, and `edge_bridge.py`.
- Add Makefile targets: `make client-vm-up`, `make client-vm-run`,
  `make client-vm-down`.

### Phase 5.2 — Deploy Kubernetes Cluster and HPA (`k8s/`)

- Add Kubernetes manifests under `k8s/`:
  - `gateway-deployment.yaml` (`requests.cpu: 100m`, `limits.cpu: 250m`)
  - `gateway-service.yaml` (ClusterIP / LoadBalancer)
  - `gateway-hpa.yaml` (`minReplicas: 2`, `maxReplicas: 6`, `averageUtilization: 60`)
  - `thingsboard-deployment.yaml` and `ingress.yaml`
- Validate locally with `kind`, then deploy to GKE or K3s.
- Verify live HPA scaling (`kubectl get hpa -w`) and pod self-healing
  (`kubectl delete pod`).

### Phase 5.3 — Configure External Load Balancer (Layer 1)

- Configure Google Cloud External Load Balancing or Nginx HA LB with health
  checks pointing to the Primary K8s backend (80%) and Secondary PSU Proxmox VE
  backend (20% / Failover).
- Verify failover by temporarily disabling the primary backend and confirming
  traffic routes to the secondary node.

### Phase 5.4 — Evidence, Rubric, and Presentation Update

- Run both Client #1 (laptop) and Client #2 (GCE VM) at ~150 msg/s and capture
  screenshots of Cloud Run scaling, `kubectl get hpa -w`, pod distribution, and
  External LB failover.
- Update `docs/RUBRIC.md`, `docs/IMPLEMENTATION_PLAN.md`, and
  `docs/presentation/SDA_Hybrid_IoT_Platform.pptx`.
- Run `make destroy` on temporary Phase 5 cloud resources after verification to
  protect the FinOps budget.

## 7. Acceptance Checks

Phase 5 is complete when all five checks pass and are recorded:

1. Both Client #1 (laptop) and Client #2 (`sda-iot-client-vm`) stream telemetry
   simultaneously through Pub/Sub -> Cloud Function -> External LB -> K8s.
2. Cloud Function Gen 2 scales above `3` active instances under dual-client
   load and returns to `0` when idle.
3. `kubectl get hpa` scales gateway pods from `2` to at least `4` replicas when
   load exceeds 60% CPU and scales back down when load stops.
4. Deleting a running pod (`kubectl delete pod`) triggers automatic pod
   replacement with no dashboard outage.
5. External Load Balancer routes traffic across GCP K8s and PSU Proxmox VE and
   fails over when the primary target becomes unhealthy.
