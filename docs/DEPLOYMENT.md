# Deployment Plan

The plan has phases. Each phase gives a system that you can show.
If a later phase fails, the earlier phases still work.

## Phase 0 — Local test (laptop)

1. Run `docker compose up -d`. This starts the ThingsBoard CE stack.
2. Check the system:
   - Log in to the web interface.
   - Create a device.
   - Start the built-in simulator.
   - Open a dashboard.
3. Memory note: the full stack needs about 4–6 GB of RAM.
   If the laptop is too small, run this phase on a cheap VM instead.
   The compose file is the same.

**Done when:** the dashboard shows live data on the laptop.

## Phase 1 — Infrastructure code (Terraform to GCE)

1. Write the Terraform module. It must create:
   - a network and firewall rules (ports 22, 80, 443, 1883, 8883)
   - a Compute Engine VM (size e2-medium)
   - a static IP address
   - a service account
2. The VM pulls the repository and runs `make deploy`.
3. Budget note: a VM that runs all day uses the free credit
   in about 2–3 months. Take a snapshot and stop the VM
   between presentation runs.

**Done when:** `terraform apply` builds the whole VM from nothing.

## Phase 2 — Serverless pipeline

1. Create the Pub/Sub topic `telemetry`.
   The simulator sends data to this topic.
2. Write the Cloud Function. It does three steps:
   - read the topic,
   - decode the JSON data,
   - send the data to the ThingsBoard REST API.
3. Add Cloud Scheduler jobs for the backup and the reports.

**Done when:** data from the laptop simulator appears in the cloud dashboard.

## Phase 3 — Edge, domain, security

1. Put an nginx proxy in front of ThingsBoard.
   Add Google Cloud Load Balancing if you have a second instance.
2. Point your domain to the static IP with Cloud DNS.
   Use a Google-managed TLS certificate. Force HTTPS.
   Use MQTT over TLS on port 8883.
3. Set up IAM. Give each service account only the permissions it needs.
   Create two ThingsBoard user accounts for the multi-user test.

**Done when:** the platform works at `https://<your-domain>` with a valid TLS certificate.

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

## Makefile commands

The Makefile is the one place for all commands:

```
make up          Start the local stack
make down        Stop the local stack
make deploy      Run terraform apply and set up the VM
make backup      Run pg_dump and send the file to Cloud Storage
make snapshot    Take a GCE disk snapshot
make demo        Start the simulator and open the dashboard
```