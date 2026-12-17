# Development Environment

## Rules

- **The Makefile is the one entry point.**
  All operations go through Make targets.
  Do not build a second system that does the same work.
- **Pixi** manages the Python and Terraform tools in one lock file.
  Keep `pixi.toml` and `pixi.lock` in the repository root.
- The Makefile runs project commands through the locked Pixi environment.

## Install tools and set up Pixi

Install Docker by following the instructions for your operating system.
Docker runs ThingsBoard and PostgreSQL. Install Pixi by following the
[official installation guide](https://pixi.sh/latest/installation/).

On Linux or macOS, you can use:

```
curl -fsSL https://pixi.sh/install.sh | sh
```

On Windows PowerShell, you can use:

```
powershell -ExecutionPolicy Bypass -c "irm -useb https://pixi.sh/install.ps1 | iex"
```

Restart your terminal after you install Pixi. Check that the command works:

```
pixi --version
```

From the project root, run `make setup`. This target installs the locked
Python and Terraform tools. Pixi installs the versions from `pixi.toml`.
The lock file, `pixi.lock`, records the exact package versions.
`make setup` does not install Docker or Pixi itself.

The Makefile runs tools through `pixi run --locked`. You do not need to
activate the environment or add a Pixi prefix to Make targets. For example:

```
make test-functional
make tf-init
make plan                          # Restrict web and MQTT to your current IP
make deploy                        # Deploy with restricted access
make deploy ACCESS_MODE=presentation # Public web; MQTT stays restricted
make destroy                       # Remove Terraform-managed resources
```

For cloud deployment, first authenticate both gcloud and Terraform:

```
gcloud auth login
gcloud config set project YOUR_PROJECT_ID
gcloud auth application-default login
```

Copy `terraform/terraform.tfvars.example` to `terraform/terraform.tfvars` and
set `project_id`. The project ID is an identifier, not a password. Do not put
access tokens or credential files in `.env` or Git. Then run `make tf-init`,
`make tf-validate`, and `make plan`. Review the plan before `make deploy`.
The VM clones the current Git branch, so commit and push the code you want it
to run before deployment. The deployment script installs Google Cloud CLI on
the VM before it reads the database password from Secret Manager. Run
`make destroy` after the test to remove billable resources. Keep Terraform
state until destroy completes.

To run a Python command in the environment without a long-lived shell, use:

```
pixi run --locked python --version
pixi run --locked python -m unittest discover -s tests/functional -v
```

To open an activated shell, run `pixi shell` from the project root. Run
`python --version` or another command there. Run `exit` to leave the shell.

For Bash or Zsh, you can also activate the environment in the current shell:

```
eval "$(pixi shell-hook --shell bash)"
```

Use `--shell zsh` for Zsh. Run `deactivate` to leave the activated environment.
The shell hook needs Bash or Zsh syntax. Do not use it in a different shell.

## Local stack

```
make up                    # Start the local stack after database setup
make test                  # Check the local services
make test-functional       # Check the stack and run functional tests
```

`make setup` and `make deps` install the Pixi environment. Test targets also
run Pixi with `--locked`. Use `pixi shell` or `pixi run --locked` for manual
Python commands.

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