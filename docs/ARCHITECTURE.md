# System Architecture

## 1. Overview

The repository implements the local ThingsBoard and PostgreSQL stack, Terraform deployment to a Google Cloud VM, a device simulator, an MQTT-to-Pub/Sub bridge, and a Cloud Function. The Phase 1 VM was deployed and tested, then removed with `make destroy`. The Phase 2 cloud data path was also tested end to end. The test record is in `docs/IMPLEMENTATION_PLAN.md`. No Google Cloud VM is running now. The PSU Proxmox VM edge test is still required. TLS, backups, and recovery are not implemented.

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
  The project includes its configuration in `edge/mosquitto.conf`.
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
- **Load balancer (planned).** An nginx proxy can sit in front of ThingsBoard.
  A cloud load balancer is useful if the design has multiple instances.
  Neither is configured yet.
- **Cloud DNS and TLS (planned).** A domain and managed certificate can
  provide HTTPS. They are not configured yet.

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

The Phase 2 cloud test used HTTP to reach ThingsBoard and plain MQTT at the
edge. Do not use sensitive or production data on this path. Phase 3 must add
HTTPS and MQTT over TLS before the project can claim encrypted transport.

Terraform defines service accounts for the cloud pipeline. Review and test
their permissions before deployment. Do not store credentials in the
repository.

Scheduled database backups, disk snapshots, and a practiced recovery test are
planned. They are not implemented.