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
set `project_id`. To grant an operator access to connect to the VM, add their
Google account as an entry in `ssh_admin_members`. The project ID is an
identifier, not a password. Do not put access tokens or credential files in
`.env` or Git. Then run `make tf-init`, `make tf-validate`, and `make plan`.
Review every planned create, change, and destroy action before you continue.
The deployment needs a committed and pushed branch because the VM clones that
branch. Check `git status` before you run `make deploy`.

`make deploy` applies the Terraform plan and then runs the deployment script.
The script connects through Google Cloud Identity-Aware Proxy (IAP), installs
the VM tools, reads the database password from Secret Manager, starts the
Compose stack, and checks the web and MQTT listeners. The operator needs
gcloud authentication and the IAM permissions required by the plan and IAP.
The Google Cloud project must have billing enabled. Google Cloud can charge
for resources while they exist.

The deploy command asks Terraform for approval. In a non-interactive shell,
Terraform cannot read the approval prompt and can exit with `error asking for
approval: EOF`. An operator can run `TF_CLI_ARGS_apply=-auto-approve make
deploy` only after reviewing the plan and choosing to skip Terraform's
confirmation prompt. This does not bypass IAM or other safety checks.

After the test, run `make destroy` and confirm the Terraform output reports
that resources were destroyed. Keep Terraform state until destroy completes.
Check the Google Cloud Console or billing report for any remaining resources
or charges. Billing data can take time to update.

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
make test-functional       # Check the stack, run tests, then stop containers
```

`make setup` and `make deps` install the Pixi environment. Test targets also
run Pixi with `--locked`. Use `pixi shell` or `pixi run --locked` for manual
Python commands.

- The default logins are sysadmin@thingsboard.org and tenant@thingsboard.org.
  Change these passwords at the first login.
  Do not put passwords in the repository.
- `make test` and `make test-functional` stop the local Compose containers when the checks finish, even if a check fails. They keep persistent Compose volumes and data. `make test-functional` also starts a temporary stack for fresh database and telemetry tests. That test removes only its own containers and volumes.
- Memory: the full stack needs about 4–6 GB of RAM.
  For development only, you can use the single-node version with the
  embedded database. The production system uses PostgreSQL.

## Simulator and Pub/Sub pipeline

The repository includes a multithreaded simulator, Mosquitto configuration,
MQTT-to-Pub/Sub bridge, Cloud Function, and Terraform resources for the Google
Cloud pipeline. Use the root Pixi environment for Python dependencies.

Run all offline unit and config checks with `make test-unit` (or run individual
suites with `make test-simulator`, `make test-pipeline`, `make test-security`,
and `make test-recovery`). Use `make simulate` to provision local demo devices and
send telemetry. Use `make edge-up` / `make edge-down` to manage the local edge
Mosquitto container, and `make edge-bridge` to run the bridge. The simulator
sends JSON with the fields `device`, `ts`, `temperature`, `humidity`, and
`battery`. The function validates the message and forwards valid telemetry to
ThingsBoard.

Live Phase 3 TLS (`https://iot.jirakornsukmee.com`, MQTT/TLS port `8883`, and
Pub/Sub -> Cloud Function Gen 2 -> HTTPS ThingsBoard) passed on 2026-12-23.
Change default ThingsBoard passwords before leaving the VM online long-term or
presenting. Deploying the simulator, Mosquitto, and bridge on a PSU Proxmox VM
and verifying the cloud path from that host remains required for Phase 2b.

## Environments

| Environment | Use | Artifact |
|---|---|---|
| Laptop | Fast local development and tests | Docker Compose and Pixi |
| PSU Proxmox VM | Required Phase 2 edge host | simulator, Mosquitto, and bridge |
| GCE VM | Cloud presentation system | Terraform deployment of the ThingsBoard stack |
| GKE (optional) | Kubernetes version | official ce-k8s scripts |

## Project rules

1. Do not change cloud resources by hand.
   Use Terraform or the scripts in the repository.
2. Finish each phase with a working system. Then start the next phase.
3. Put passwords in environment variables or Secret Manager.
   Do not put passwords in the repository.
4. Make one commit per phase. Tag the presentation-ready state.