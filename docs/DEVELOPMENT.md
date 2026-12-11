# Development Environment

## Rules

- **The Makefile is the one entry point.**
  All operations go through Make targets.
  Do not build a second system that does the same work.
- **Pixi** manages the Python environment and can also manage dependencies
  for other languages in one lock file.
  Keep `pixi.toml` and `pixi.lock` in the repository root.
- **mise** can pin tools such as Terraform and gcloud.
  The Makefile stays in charge of project commands.

## Local stack

```
make up                    # Start the local stack after database setup
make test                  # Check the local services
make test-functional       # Check the stack and run functional tests
```

- The default logins are sysadmin@thingsboard.org and tenant@thingsboard.org.
  Change these passwords at the first login.
  Do not put passwords in the repository.
- `make test-functional` checks the normal local services. It also starts a temporary stack for fresh database and telemetry tests. The test removes only its own containers and volumes.
- Memory: the full stack needs about 4–6 GB of RAM.
  For development only, you can use the single-node version with the
  embedded database. The production system uses PostgreSQL.

## Simulator

- The simulator lives in `simulator/`. Use the root Pixi environment for its dependencies.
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
| Laptop | Local development and tests | Docker Compose and Pixi |
| GCE VM | The presentation system | same compose file, Terraform setup |
| GKE (optional) | Kubernetes version | official ce-k8s scripts |

## Project rules

1. Do not change cloud resources by hand.
   Use Terraform or the scripts in the repository.
2. Finish each phase with a working system. Then start the next phase.
3. Put passwords in environment variables or Secret Manager.
   Do not put passwords in the repository.
4. Make one commit per phase. Tag the presentation-ready state.