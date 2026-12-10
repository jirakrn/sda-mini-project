# Implementation Plan

## Goal

Build the platform in small phases. Keep the local Docker Compose stack working at every phase. The Makefile is the entry point for project commands.

A test gives evidence about the checks that it runs. It does not prove that the whole system has no defects. This plan uses a fast local check first, then an end-to-end data check before cloud deployment.

## Phase 0 — Reproducible local stack

**Scope:** Run ThingsBoard CE and PostgreSQL with Docker Compose. Initialize a new database without manual commands. Check the database schema, web UI, REST API health endpoint, and MQTT listener with `make test`.

**Tasks:**

- `make up` waits for PostgreSQL to become healthy.
- If the ThingsBoard schema is missing, `make up` runs the ThingsBoard installer once. It loads the built-in demo data for local exploration.
- `make up` starts ThingsBoard after database setup.
- `make test` checks the schema, web UI, REST API health endpoint, and MQTT listener. It prints recent logs when a check fails.
- Keep existing named volumes. Do not delete user data during startup or tests.
- Keep deployment and development docs accurate for implemented services and Make targets.

**Acceptance:**

- A new Compose volume starts from `make test` without manual SQL or installer commands.
- A second `make up` does not run the installer again.
- `make test` passes twice on an initialized stack and returns a non-zero status when a required service is unavailable.
- `docker compose config --quiet` passes.

**Not covered:** The current test checks that MQTT accepts a TCP connection. It does not publish telemetry or check that ThingsBoard stores it. Add the data-path test before claiming Phase 0 is complete.

## Phase 1 — Local telemetry test

**Scope:** Prove that device data reaches ThingsBoard and can be read back.

**Tasks:**

- Add a repeatable test that sends a unique telemetry sample through MQTT using a demo device or a test device created by the test.
- Query the ThingsBoard API for the same device and key. Verify that the sent value appears.
- Keep test data and device names distinct from user data. Document how to clean test data if cleanup is needed.
- Make the test run through a Make target. Do not require a browser or manual dashboard steps.

**Acceptance:** The automated test sends and reads back telemetry. A dashboard check remains a useful visual demonstration, not the only evidence.

## Phase 2 — Terraform and VM

**Scope:** Create the Google Cloud VM and network with Terraform. Deploy the already tested Compose stack.

**Tasks:**

- Add Terraform for the network, firewall, VM, static IP, and least-privilege service account.
- Keep secrets out of source control. Read them from environment variables or Secret Manager.
- Add Make targets for plan, apply, and deploy. Do not add cloud resources by hand.
- Test the deployment from a clean VM.

**Acceptance:** Terraform creates the VM from an empty project setup, and the deployment starts ThingsBoard without manual configuration.

## Phase 3 — Pub/Sub pipeline

**Scope:** Send simulator messages through Google Cloud Pub/Sub to ThingsBoard.

**Tasks:**

- Add the edge broker configuration and simulator.
- Add the Cloud Function that validates the message and sends telemetry to ThingsBoard.
- Add tests for valid messages, invalid messages, and API errors.
- Add a Make target for local tests and a controlled deployment target.

**Acceptance:** A simulator message appears in the cloud ThingsBoard device history. Invalid input does not become telemetry.

## Phase 4 — Domain and access security

**Scope:** Provide secure user and device access.

**Tasks:**

- Configure the domain, HTTPS, and MQTT over TLS.
- Restrict firewall rules and service account permissions to required access.
- Create user roles and test access with separate accounts.
- Keep certificates, passwords, and tokens out of the repository.

**Acceptance:** Web and device traffic use the required TLS connections. Tests confirm that each account has only its intended access.

## Phase 5 — Backup and recovery

**Scope:** Recover platform data after a failure.

**Tasks:**

- Add a backup script and Make target. Store backups in Cloud Storage with restricted access.
- Add scheduled backups and disk snapshots through Terraform.
- Test database restore and VM recovery. Record the tested steps.
- Test that the service restarts after a container failure.

**Acceptance:** A tested restore recovers ThingsBoard data. The recovery procedure is documented and repeatable.

## Phase 6 — Optional Kubernetes

Start this phase only after Phases 0–5 pass.

**Scope:** Demonstrate the Kubernetes design with `kind` locally or GKE in the cloud.

**Acceptance:** A failed pod is replaced and the platform recovers. Keep this phase optional; do not let it block the Compose deployment.

## Test approach

- Run fast configuration and service checks through Make targets.
- Test component behavior before testing the whole data path.
- Test the data path with a unique sample and verify the stored result.
- Keep tests safe to repeat. Do not remove persistent user data to prepare a test.
- Report exactly which checks passed. A passing check covers only the behavior it tests.

## References

- [ThingsBoard CE Docker installation](https://thingsboard.io/docs/installation/docker/): initialize the database before starting ThingsBoard; the installer supports demo data and demo login credentials.
- [ThingsBoard CE demo account](https://thingsboard.io/docs/installation/demo-account/): documents demo users and devices.
- [Docker Compose startup order](https://docs.docker.com/compose/how-tos/startup-order): use health checks and `service_healthy` to wait for dependencies.
- [ISTQB Foundation Level Syllabus v4.0.1](https://istqb.org/wp-content/uploads/2024/11/ISTQB_CTFL_Syllabus_v4.0.1.pdf): testing finds defects but cannot prove that defects are absent.
