# AGENTS.md — rules for this project

These rules apply to all people and all AI agents that work on this project.
Read them before you write code.

## Project

- This is a Software Defined Architecture (SDA) mini-project.
- The platform core is ThingsBoard CE. Do not change the ThingsBoard core.
- All custom work goes in our own files: Terraform, the simulator,
  the Cloud Function, scripts, tests, and project configuration.
- Read `docs/ARCHITECTURE.md`, `docs/DEPLOYMENT.md`, and
  `docs/DEVELOPMENT.md` before you plan a change.
- Install Docker and Pixi by following the setup instructions in `README`.
  `make setup` installs the locked Pixi environment. It does not install
  Docker or Pixi.

## Language style

- Write all documentation and code comments in English.
- Use ASD-STE100 Simplified Technical English style:
  - short sentences, one idea per sentence
  - active voice
  - plain, common words
  - no idioms, no metaphors
- Define a technical term the first time you use it.
- Commit messages: one line, imperative mood, 50 characters or fewer.
  Example: `add terraform module for the VM`
- Do not write marketing words. Do not write filler words.

## Work rules

1. Finish one phase before you start the next phase.
   See `docs/DEPLOYMENT.md`.
2. Every change must keep the local Docker Compose stack working.
3. Use the Makefile as the entry point for project tasks. Add new project
   commands as Make targets. Use Pixi commands only for environment setup
   and manual work in the Python environment, as described in
   `docs/DEVELOPMENT.md`.
4. Do not create cloud resources by hand. Use Terraform or scripts.
5. Do not put production or personal passwords in the repository. The
   default password in `compose.yaml` is for local development only. Do not
   reuse it in a cloud or shared environment. Use environment variables or
   Secret Manager for other passwords.
6. One commit per logical change. Tag the presentation-ready state.
7. Do not add a dependency for a small feature. Check the installed
   tools first.
8. Test your change before you say it works. State only what you tested.

## Structure

```
compose.yaml        Local ThingsBoard CE stack
terraform/           Google Cloud infrastructure code
simulator/           Edge device simulator (Pixi manages dependencies)
functions/           Cloud Function source code
scripts/             Backup and deploy scripts
tests/               Functional and load tests
pixi.toml            Python environment and dependencies
pixi.lock            Locked dependency versions
Makefile             Project command entry point
README               Project overview and quick start
docs/                Documentation (STE style)
```
