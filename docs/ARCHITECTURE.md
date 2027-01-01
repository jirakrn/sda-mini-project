# System Architecture

## 1. Overview

This system is a hybrid cloud Internet of Things (IoT) platform built around
ThingsBoard Community Edition (CE) 4.3.1.9. We do not modify the ThingsBoard
Java core. All custom logic stays in Terraform, Kubernetes manifests, the Python
simulator, the edge bridge, Cloud Function Gen 2, Nginx reverse-proxy templates,
and automation scripts.

The repository supports two verified cloud deployment topologies:

- **Architecture V1 (Phases 1-4):** Single Compute Engine virtual machine
  (`sda-iot-vm`, `e2-medium`) running Docker Compose behind an Nginx Transport
  Layer Security (TLS) 1.3 reverse proxy at `https://iot.jirakornsukmee.com`.
- **Architecture V2 (Phase 5 — Active Production Design):** Full ThingsBoard CE
  microservices (17 pods, 4 Horizontal Pod Autoscalers, 3 auto-scaled worker
  nodes) on Google Kubernetes Engine (`sda-iot-gke`) behind the External TLS 1.3
  Hybrid Load Balancer (`https://iot.jirakornsukmee.com`), fed by dual edge
  clients (`Laptop` + `sda-iot-client-vm`).

## 2. Components

### 2.1 Dual Edge Clients (Load Sources)

- **Client #1 (Local laptop) and Client #2 (`sda-iot-client-vm`, `e2-small`).**
  Both hosts run the same containerized edge stack (`edge/compose.yaml` and
  `edge/Dockerfile`).
- **Multithreaded simulator (`simulator/`).** Runs one Python thread per device.
  Generates 7 telemetry metrics (`temperature`, `humidity`, `co2`, `pm25`,
  `pressure`, `rssi`, `battery`) and 4 server attributes (`location`, `zone`,
  `model`, `firmware`).
- **Mosquitto broker (`edge/mosquitto.conf`).** Listens on loopback
  `127.0.0.1:1884` so the edge broker is never exposed to the public network.
- **Batching MQTT-to-Pub/Sub bridge (`scripts/edge_bridge.py`).** Uses
  `BatchPublisher` (25 messages per batch, 100 ms flush window, 4 worker
  threads) and thread-safe OAuth token caching (supporting Google Compute Engine
  Metadata Server authentication without static key files).

### 2.2 Serverless Ingestion and External Hybrid Load Balancer

- **Google Cloud Pub/Sub (`topic: telemetry`).** Buffers high-rate bursts (~220
  messages/sec verified) from both edge clients so messages do not drop.
- **Cloud Function Gen 2 (`functions/main.py`).** Runs on Cloud Run (`min=0`,
  `max=10`). Validates the 7 telemetry fields, reads device access tokens from
  Google Secret Manager, and forwards HTTPS `POST /api/v1/{token}/telemetry`
  requests to `https://iot.jirakornsukmee.com`.
- **External TLS 1.3 Hybrid Load Balancer (`proxy/nginx-hybrid-lb.conf.template`).**
  Runs on `sda-iot-vm` (`136.85.81.72`, reserved static IP for
  `iot.jirakornsukmee.com`). Terminates HTTPS (`443`) and MQTT over TLS (`8883`)
  with Let's Encrypt certificates, adds `X-Upstream-Addr`, and routes traffic to
  GKE (`80%` primary) and PSU Proxmox VE (`20%` secondary / hot-standby
  failover via `proxy_next_upstream`).

### 2.3 GKE Kubernetes Microservices (`k8s/` and `terraform-v2/`)

- **Zonal GKE Cluster (`sda-iot-gke`).** Runs in `asia-southeast1-b` (free
  control plane tier) with Cluster Autoscaler (`1 -> 3` `e2-standard-2` nodes).
- **In-Cluster Router (`tb-router` + `tb-router-lb`).** Two Nginx pods behind a
  GCP Network LoadBalancer split `/api/v1/*` to `tb-http-transport:8081`,
  `/api/*` and WebSockets to `tb-node:8080`, `/` to `tb-web-ui:8080`, and TCP
  `:1883` to `tb-mqtt-transport:1883`.
- **Stateless Microservices with HPA (`04-tb-microservices.yaml`, `05-hpa.yaml`).**
  `tb-http-transport` (HPA `2 -> 6` pods), `tb-mqtt-transport` (HPA `2 -> 4`
  pods), `tb-web-ui` (HPA `2 -> 4` pods), and `tb-js-executor` (HPA `2 -> 4`
  pods) scale automatically when pod CPU exceeds `60%` of requested CPU.
- **Core and Backing Stateful Tier (`01-thirdparty.yaml`, `03-tb-node.yaml`).**
  `tb-node-0` (Rule Engine, High Temperature `> 35 C` alarm, Admin/Customer
  RBAC), Apache Kafka `3.8.1` (internal microservice event bus), Redis `7`
  (shared cache), ZooKeeper `3.9` (coordination), and PostgreSQL `16` (10 GiB
  PersistentVolumeClaim).

## 3. End-to-End Data Flow

```
[Client #1 Laptop] ----\
                        +--> [Cloud Pub/Sub] --> [Cloud Function Gen 2 (0..10)]
[Client #2 GCE VM] ----/                                      |
                                                        HTTPS :443
                                                              v
                                         [External TLS 1.3 Hybrid Load Balancer]
                                            (https://iot.jirakornsukmee.com)
                                                   /                  \
                                       Primary 80% /                    \ 20% / Failover
                                                  v                      v
                                      [GKE: tb-router-lb]        [PSU Proxmox VE]
                                               |                  (Node 2 Standby)
                           +-------------------+-------------------+
                           v                   v                   v
                  [tb-http-transport]     [tb-web-ui]         [tb-node-0]
                     (HPA 2..6)           (HPA 2..4)      (Core & Rule Engine)
                           \                                  /    |
                            +--------> [Kafka 3.8.1] --------+     v
                                                              [PostgreSQL 16]
                                                                   |
                                                     pg_dump (.sql.gz -> GCS Bucket)
```

## 4. Security, Observability, and Recovery

- **Least-Privilege IAM and Secrets:** Five custom Service Accounts (`sda-iot-vm`,
  `sda-iot-edge-pub`, `sda-iot-telemetry-fn`, `sda-iot-v2-gke-node`,
  `sda-iot-client-vm`). Secret Manager stores PostgreSQL passwords and device
  tokens. SSH is restricted strictly to Google Cloud Identity-Aware Proxy (IAP,
  `35.235.240.0/20`).
- **Observability (`terraform-v2/monitoring.tf`):** A 12-panel Google Cloud
  Monitoring Dashboard tracks Pub/Sub message rate, HTTP req/s, Cloud Run
  instances, HPA active pod counts, CPU vs `60%` HPA threshold, node CPU, p50/p95
  latency, pod CPU/RAM/network, Client VM #2 load, and queue backlog, paired
  with a `/healthz` Uptime Check and 3 Alert Policies.
- **Three-Layer Recovery:** (1) Docker `restart: unless-stopped` and Kubernetes
  pod self-healing, (2) compressed `pg_dump` backups (`make backup` and
  `make k8s-backup`) uploaded to private Cloud Storage buckets (7-day TTL), and
  (3) daily + on-demand GCE boot-disk snapshots (`make gvm-snapshot`).
