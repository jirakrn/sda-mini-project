# Course Rubric Mapping

The Google Sheets rubric assigns 15 marks:

- **Tools and techniques:** 10 marks. The sheet lists 22 tools and techniques at 1 mark each. This project plans to demonstrate 10 of them; the list is treated as a choice of tools, not a requirement to use all 22.
- **Slide presentation and presentation skills:** 2 marks.
- **Questions and answers:** 3 marks.

The sheet does not show which 10 tools the instructor expects each project to select. Confirm the selection rule and the chosen tools with the instructor. This document maps a proposed set of 10 tools to evidence. A planned item earns no mark until it works and is demonstrated.

## Proposed 10 tools

| Tool | Status | Planned evidence |
|---|---|---|
| Docker | Demonstrated (partial) | ThingsBoard CE and PostgreSQL run in Compose. Mosquitto configuration exists in `edge/mosquitto.conf`, but Mosquitto is not part of the local Compose stack. |
| Cloud function | Demonstrated (partial) | `functions/main.py` validates Pub/Sub messages and sends valid telemetry to ThingsBoard. Component tests and a cloud end-to-end test are recorded. TLS is not in use. |
| VM | Demonstrated (partial) | Phase 1 GCE VM deployment passed and was destroyed. The required PSU Proxmox edge-host test is still outstanding. |
| Terraform | Demonstrated (partial) | Terraform created the Phase 1 GCE resources and now defines the Pub/Sub pipeline in `terraform/pipeline.tf`. Phase 2 resources and teardown evidence need review before claiming full coverage. |
| Git | Partial | The repository has version history. Add and verify a presentation-ready tag if required by the course. |
| Makefile | Implemented (partial) | Make targets cover the simulator, pipeline tests, and deployment checks. The PSU edge-host workflow is not yet demonstrated. |
| Pub/Sub | Demonstrated (partial) | The recorded cloud test sent simulator messages through Google Cloud Pub/Sub to ThingsBoard. The PSU Proxmox source test remains outstanding. |
| Security | Partial | Terraform uses service accounts and Secret Manager. The Phase 2 test used HTTP and plain MQTT. Add HTTPS, MQTT over TLS, and access-control tests before claiming full coverage. |
| Hybrid clouds | Planned | The recorded cloud path works from its tested host. Verify the same path from the required PSU Proxmox VM to demonstrate the hybrid setup. |
| IoTs | Demonstrated (partial) | The simulator sends telemetry for three devices, and the recorded cloud test showed their data in the ThingsBoard dashboard. |

## Other listed tools

These are alternatives, not additional project requirements under the proposed 10-tool selection. If the instructor requires a different selection, update the plan and evidence list.

| Tool | Project status or note |
|---|---|
| Multithreading | Implemented in `simulator/`; the simulator runs one thread per simulated device. `make test-simulator` passed 7 tests. |
| Parallel programming | Implemented in the simulator as concurrent device threads; add a live demonstration if selected. |
| Concurrency | The simulator sends from concurrent device threads. The cloud function handles Pub/Sub-triggered messages. Add a focused concurrency test if selected. |
| OpenStack | Not selected. PSU Proxmox is not OpenStack. Use OpenStack only if the instructor requires it or accepts an available OpenStack environment. |
| Load balancer | Not selected; no load balancer is configured. |
| Kubernetes | Not selected; no `kind` or GKE deployment is planned for the 10-tool set. |
| Scheduler | Not selected; no Cloud Scheduler jobs are configured. |
| Snapshot | Not selected; no snapshot schedule or restore test exists. |
| Backup | Not selected; backup and restore are separate work not included in the proposed 10 tools. |
| Multiusers | Not selected; separate ThingsBoard user roles are not yet tested. |
| Other I — monitoring | ThingsBoard dashboards exist, but no project-specific alarm demo is documented. Not selected. |
| Other II — resilience | No failure-and-recovery demonstration is planned in the proposed 10 tools. |

## Presentation and questions

These marks need separate evidence. Prepare slides that show the architecture, the 10 selected tools, test results, and known limits. Prepare to explain design choices, security limits, and the live data path. The project cannot claim these marks until the presentation and question session are assessed.

## Current result

The proposed selection contains 10 tools, but several are still partial and the PSU edge-host test remains outstanding. The project does **not** currently demonstrate all 10. Do not claim full marks from this mapping. Confirm the selection rule with the instructor, finish and test each selected tool, and assess presentation and questions separately.
