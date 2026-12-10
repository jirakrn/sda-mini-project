# Deployment Plan

The plan has phases. Each phase gives a system that you can show.
If a later phase fails, the earlier phases still work.

## Phase 0 — Local test (laptop)

1. Run `make test`. It starts PostgreSQL, initializes a new database if needed, starts ThingsBoard CE, and checks the schema, web UI, REST API health route, and MQTT listener. It does not prove that telemetry reaches storage.
2. Log in to the web interface. Create a device, start the built-in simulator, and open a dashboard.
3. Memory note: the full stack needs about 4–6 GB of RAM.
   If the laptop is too small, run this phase on a cheap VM instead.
   The compose file is the same.

**Done when:** the dashboard shows live data on the laptop.

## Phase 1 — Local telemetry test

1. Send a unique test value to ThingsBoard through MQTT.
2. Read the value through the ThingsBoard API.

**Done when:** an automated test confirms that the value reaches ThingsBoard storage. This test is not implemented yet.

## Phase 2 — Infrastructure code (Terraform to GCE)

1. Write the Terraform module. It must create:
   - a network and firewall rules (ports 22, 80, 443, 1883, 8883)
   - a Compute Engine VM (size e2-medium)
   - a static IP address
   - a service account
2. The VM pulls the repository and runs the deployment target that this phase adds.
3. Budget note: a VM that runs all day uses the free credit
   in about 2–3 months. Take a snapshot and stop the VM
   between presentation runs.

**Done when:** `terraform apply` builds the whole VM from nothing.

## Phase 3 — Serverless pipeline

1. Create the Pub/Sub topic `telemetry`.
   The simulator sends data to this topic.
2. Write the Cloud Function. It does three steps:
   - read the topic,
   - decode the JSON data,
   - send the data to the ThingsBoard REST API.
3. Add Cloud Scheduler jobs for the backup and the reports.

**Done when:** data from the laptop simulator appears in the cloud dashboard.

## Phase 4 — Edge, domain, security

1. Put an nginx proxy in front of ThingsBoard.
   Add Google Cloud Load Balancing if you have a second instance.
2. Point your domain to the static IP with Cloud DNS.
   Use a Google-managed TLS certificate. Force HTTPS.
   Use MQTT over TLS on port 8883.
3. Set up IAM. Give each service account only the permissions it needs.
   Create two ThingsBoard user accounts for the multi-user test.

**Done when:** the platform works at `https://<your-domain>` with a valid TLS certificate.

## Phase 5 — Recovery

1. Backup: run `pg_dump`. Send the file to Cloud Storage.
   Cloud Scheduler starts this job. Test the restore.
2. Snapshots: make a GCE disk snapshot. Show the VM restore.
3. Failure test: stop the server container.
   Show that the restart policy brings the service back.
   With GKE, show that Kubernetes reschedules the pod.

**Done when:** you have a recovery procedure that you practiced.

## Phase 6 — Kubernetes (optional)

Do this phase only when Phases 0–5 work.

1. Local: run a `kind` cluster that copies the target design.
2. Cloud: use GKE with the official `thingsboard/thingsboard-ce-k8s` scripts.
3. Test: delete a pod during the presentation.
   Show that the system heals and scales while the dashboards run.

## Current Makefile commands

The Makefile is the one place for implemented project commands:

```
make deps              Install locked Python dependencies
make up                Start the local stack
make test              Check local services
make test-functional   Run API checks against the local stack
make test-load         Run a short HTTP smoke test
make test-stress       Run an approved preproduction load test
make logs              Follow ThingsBoard logs
make ps                Show Compose service status
make down              Stop containers and networks
```

The Terraform deployment, backup, snapshot, and simulator targets are not implemented yet. Add them in the phase that needs them.