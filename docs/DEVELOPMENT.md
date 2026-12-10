# Development Environment

## Rules

- **The Makefile is the one entry point.**
  All operations go through Make targets.
  Do not build a second system that does the same work.
- **mise** pins the tool versions only: terraform, gcloud, python or go.
  Use mise if team members need the same versions.
  The Makefile stays in charge.
- **pixi** manages the simulator dependencies.
  It does not manage infrastructure tasks.

## Local stack

```
docker compose up -d      # ThingsBoard CE, PostgreSQL, broker
```

- The default logins are admin@thingsboard.org and tenant@thingsboard.org.
  Change these passwords at the first login.
  Do not put passwords in the repository.
- Memory: the full stack needs about 4–6 GB of RAM.
  For development only, you can use the single-node version with the
  embedded database. The production system uses PostgreSQL.

## Simulator

- The simulator lives in `simulator/`. Pixi manages its dependencies.
- Design: you set the number of devices.
  Each device gets one thread or one async task.
  Each device sends data at a set time interval.
  Local mode uses plain MQTT. Cloud mode uses MQTT over TLS.
- Data format: the simulator sends this JSON:
  `{device, ts, temperature, humidity, battery}`
  The dashboard and the Pub/Sub pipeline read the same format.

## Environments

| Environment | Use | Artifact |
|---|---|---|
| Laptop | Development, Phase 0 test | docker compose |
| GCE VM | The presentation system | same compose file, Terraform setup |
| GKE (optional) | Kubernetes version | official ce-k8s scripts |

## Project rules

1. Do not change cloud resources by hand.
   Use Terraform or the scripts in the repository.
2. Finish each phase with a working system. Then start the next phase.
3. Put passwords in environment variables or Secret Manager.
   Do not put passwords in the repository.
4. Make one commit per phase. Tag the presentation-ready state.