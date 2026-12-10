# AGENTS.md — rules for this project

These rules apply to all people and all AI agents that work on this project.
Read them before you write code.

## Project

- This is a Software Defined Architecture (SDA) mini-project.
- The platform core is ThingsBoard CE. Do not change the ThingsBoard core.
- All custom work goes in our own files: Terraform, the simulator,
  the Cloud Function, and the scripts.
- Read `docs/ARCHITECTURE.md`, `docs/DEPLOYMENT.md`, and
  `docs/DEVELOPMENT.md` before you plan a change.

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
3. The Makefile is the one entry point. Add new commands as Make targets.
4. Do not create cloud resources by hand. Use Terraform or scripts.
5. Do not put passwords in the repository.
   Use environment variables or Secret Manager.
6. One commit per logical change. Tag the presentation-ready state.
7. Do not add a dependency for a small feature. Check the installed
   tools first.
8. Test your change before you say it works. State only what you tested.

## Structure

```
compose.yaml        Local ThingsBoard CE stack
terraform/          Google Cloud infrastructure code
simulator/          Edge device simulator (Pixi manages dependencies)
functions/          Cloud Function source code
scripts/            Backup and deploy scripts
Makefile            All commands start here
docs/               Documentation (STE style)
```