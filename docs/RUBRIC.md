# Course Criteria Mapping

The course gives 15 marks:
- tools and techniques: 10 marks (1 mark for each tool)
- slide presentation: 2 marks
- questions and answers: 3 marks

| # | Criterion | How the project covers it | Where you show it |
|---|---|---|---|
| 1 | Multithreading | The simulator has one thread per device | `simulator/` code, live test |
| 2 | Parallel programming | The devices send data at the same time. The backup jobs run in parallel | simulator, Cloud Scheduler |
| 3 | Concurrency | The simulator publishes data at the same time. Pub/Sub readers work alone | simulator, Cloud Function |
| 4 | Openstack | This does not fit Google Cloud. This is the one gap | none |
| 5 | Docker | ThingsBoard CE and the broker run in Docker Compose | `compose.yaml` |
| 6 | Cloud function | A Cloud Function reads Pub/Sub and sends data to ThingsBoard | `functions/` |
| 7 | VM | A Compute Engine VM runs the platform | `terraform/` |
| 8 | Terraform | Terraform builds all cloud resources | `terraform/` |
| 9 | Git | The project has version history and phase tags | repository history |
| 10 | Makefile | All commands start from the Makefile | `Makefile` |
| 11 | Pub/Sub | Google Cloud Pub/Sub carries the messages | topic and subscriptions |
| 12 | Load balancer | nginx proxy, Google Cloud Load Balancing | VM setup |
| 13 | Kubernetes | Optional GKE tier. Local `kind` test. Self-healing demo | ce-k8s scripts |
| 14 | Scheduler | Cloud Scheduler jobs for backup and reports | scheduler setup |
| 15 | Snapshot | GCE disk snapshots. Show the VM restore | Terraform or console |
| 16 | Backup | Scheduled `pg_dump` to Cloud Storage. Test the restore | `scripts/backup` |
| 17 | Security | TLS on all links, IAM permissions, user roles | domain setup, IAM |
| 18 | Hybrid clouds | The simulator runs at the edge. The platform runs in the cloud | design picture |
| 19 | Multiusers | IAM identities. Two ThingsBoard user accounts | two-account demo |
| 20 | IoTs | The simulator acts as a fleet of sensor devices | dashboard |
| 21 | Other I | Monitoring: ThingsBoard dashboards and alarms | live dashboard |
| 22 | Other II | Resilience: show a failure and the recovery | Phase 4 or 5 demo |

Result: the project covers 21 of the 22 criteria.
The only gap is Openstack, which does not fit a Google Cloud project.
Target: at least 10 tool marks, with margin.