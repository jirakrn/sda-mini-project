# System Architecture

## 1. Overview

The architecture below describes the target design. The repository implements the local ThingsBoard and PostgreSQL stack and Terraform deployment to a Google Cloud VM. The Phase 1 VM was deployed and tested, then removed with `make destroy`. No cloud VM is running now. Tests check the local web interface, REST API, and MQTT telemetry data path. The simulator, cloud pipeline, TLS endpoint, and recovery components are planned, not implemented.

This system is a hybrid cloud IoT platform.
A device simulator at the edge sends sensor data with MQTT.
The platform runs in Google Cloud.
The platform stores the data, checks the rules, raises alarms,
and shows dashboards to users.

## 2. Components

### 2.1 Edge part (on your computer)

- **Device simulator.** The program has many threads.
  Each thread acts like one sensor device.
  Each device sends data at a set time interval.
  The data contains temperature, humidity, and battery level.
  The simulator sends the data with MQTT and TLS.
- **Edge broker.** A local MQTT broker. It collects the simulator data.
  It also forwards the data to Google Cloud Pub/Sub.

### 2.2 Cloud part (Google Cloud)

- **Virtual machine (VM).** A Compute Engine VM runs the platform.
  Terraform creates the VM and its network settings.
- **ThingsBoard CE.** The platform core. It manages the devices.
  It stores the sensor data. It runs the rule engine.
  It shows real-time dashboards. It controls user accounts and roles.
- **Google Cloud Pub/Sub.** This is the message system.
  The edge part sends data to a Pub/Sub topic.
  A serverless program reads the topic.
- **Cloud Function.** This program reads the Pub/Sub topic.
  It decodes the data. Then it sends the data to ThingsBoard
  with the ThingsBoard REST API.
- **Cloud Scheduler.** This service starts jobs at set times.
  It starts the backup job and the report jobs.
- **Load balancer.** An nginx proxy sits in front of ThingsBoard.
  It distributes client traffic. It can balance two or more instances.
- **Cloud DNS and TLS.** Your domain points to the platform.
  Google manages the TLS certificate. All traffic uses HTTPS.

### 2.3 Kubernetes part (optional)

- **GKE.** This is an option for the platform runtime.
  Use the official `thingsboard/thingsboard-ce-k8s` scripts.
  Kubernetes restarts failed work automatically.
  You can also test this on a local `kind` cluster.

## 3. Data flow

```
[simulator threads] --MQTT/TLS--> [edge broker] --> [Google Pub/Sub]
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
- **The hybrid design is deliberate.** The simulator runs at the edge.
  The platform runs in the cloud. This shows a real IoT setup.
- **Develop locally first.** Docker Compose on your laptop is the test bed.
  The same files run on the VM. Only Terraform and gcloud commands differ.
- **Use REST for the cloud link.** The native Pub/Sub link needs the paid
  ThingsBoard edition. So a small Cloud Function does the job instead.

## 5. Security and recovery

- The system uses TLS for all links: edge to broker, broker to cloud, client to server.
- IAM service accounts get the minimum permissions they need.
- The system runs scheduled database backups. The system also takes disk snapshots.
- Failure test: stop the server during the presentation.
  The restart policy brings the service back. The dashboards recover.