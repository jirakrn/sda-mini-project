# System Architecture

## 1. Overview

The repository implements and verifies the local ThingsBoard and PostgreSQL
stack, Terraform deployment to a Google Cloud VM, a device simulator, an edge
Mosquitto Compose stack, an MQTT-to-Pub/Sub bridge, a Cloud Function Gen 2,
and the Phase 3 Nginx TLS reverse proxy (`compose.cloud.yaml` and `proxy/`).
Live HTTPS (`https://iot.jirakornsukmee.com`), MQTT over TLS (`8883`),
Customer-role HTTP 403 isolation, and Pub/Sub -> Cloud Function -> HTTPS
ThingsBoard ingestion passed on 2026-12-23. The test record is in
`docs/IMPLEMENTATION_PLAN.md`. The PSU Proxmox VM edge test (Phase 2b),
backups, snapshots, and recovery (Phase 4) remain required.

This system is a hybrid cloud IoT platform.
A device simulator at the edge sends sensor data with MQTT.
The platform runs in Google Cloud.
The platform stores the data, checks the rules, raises alarms,
and shows dashboards to users.

## 2. Components

### 2.1 Edge components

- **Device simulator.** The simulator runs one thread per sensor device.
  It sends JSON data over MQTT. It can send data directly to ThingsBoard
  or to the edge broker.
- **Mosquitto broker.** The broker accepts simulator messages on the edge.
  The project runs it with `edge/compose.yaml` and `edge/mosquitto.conf`,
  binding host port `127.0.0.1:1884`.
- **MQTT-to-Pub/Sub bridge.** The bridge reads messages from Mosquitto
  and publishes them to Google Cloud Pub/Sub. Component tests cover the
  bridge and function. Deploying these edge components on the PSU Proxmox VM
  and repeating the cloud test from that VM remains required.

### 2.2 Cloud part (Google Cloud)

- **Virtual machine (VM).** A Compute Engine VM runs the platform.
  Terraform creates the VM and its network settings.
- **ThingsBoard CE.** The platform core. It manages the devices.
  It stores the sensor data. It runs the rule engine.
  It shows real-time dashboards. It controls user accounts and roles.
- **Google Cloud Pub/Sub.** This is the cloud message system.
  The bridge sends data to a Pub/Sub topic. A serverless function reads it.
- **Cloud Function.** This program reads the Pub/Sub topic.
  It decodes the data. Then it sends the data to ThingsBoard
  with the ThingsBoard REST API.
- **Cloud Scheduler (planned).** It will start backup and report jobs
  at set times. No scheduler job is configured yet.
- **Nginx TLS proxy (verified live).** `compose.cloud.yaml` and
  `proxy/nginx.conf.template` terminate HTTPS (443) and MQTT over TLS (8883)
  with Let's Encrypt certificates, while keeping plain ports on `127.0.0.1`.
  Multi-instance cloud load balancing is not configured.
- **Domain and TLS (verified live).** Cloudflare DNS (`DNS only`) points
  `iot.jirakornsukmee.com` to the Terraform static IP. Let's Encrypt
  certificate issuance, HTTPS 200, HTTP-to-HTTPS redirect, MQTT/TLS 8883,
  and Customer-role HTTP 403 checks passed on 2026-12-23.

### 2.3 Kubernetes part (optional)

- **GKE.** This is an option for the platform runtime.
  Use the official `thingsboard/thingsboard-ce-k8s` scripts.
  Kubernetes restarts failed work automatically.
  You can also test this on a local `kind` cluster.

## 3. Data flow

```
[simulator threads] --MQTT--> [Mosquitto] --> [bridge] --> [Google Pub/Sub]
                                                               |
                                                         [Cloud Function]
                                                               |
                                                               v
                                                     [ThingsBoard CE on the VM]
                                                |          |
                                         rule engine   dashboards (users)
                                                |
                                          alarms
```

Backup path: the system runs `pg_dump`. The backup goes to a Cloud Storage bucket.
Cloud Scheduler starts this job. Disk snapshots protect the VM.

## 4. Design decisions

- **Use ThingsBoard CE as it is.** Do not fork the core.
  A fork of a large Java program is not practical.
  All custom work stays in the deployment layer.
  This keeps the system stable for the presentation.
- **The hybrid design is deliberate.** The simulator and Mosquitto broker
  run at the edge. The platform and Pub/Sub pipeline run in the cloud.
- **Develop locally first.** Docker Compose on your laptop is the local test bed.
  The PSU Proxmox VM is the required edge host for the final edge-to-cloud test.
  The repository includes the simulator, Mosquitto configuration, and bridge,
  but the PSU VM test is not yet recorded.
- **Use REST for the cloud link.** The native Pub/Sub link needs the paid
  ThingsBoard edition. So a small Cloud Function does the job instead.

## 5. Security and recovery

Phase 3 TLS is verified live on `https://iot.jirakornsukmee.com` (`443`) and
`iot.jirakornsukmee.com:8883` (`Verify return code: 0 (ok)`), and Cloud
Function Gen 2 now forwards telemetry over HTTPS. Change the default
ThingsBoard `sysadmin` and `tenant` passwords before leaving the VM online
long-term or presenting.

Terraform defines service accounts for the cloud pipeline. Review and test
their permissions before deployment. Do not store credentials in the
repository.

Scheduled database backups, disk snapshots, and a practiced recovery test are
planned. They are not implemented.