# Test Guide

## Purpose

Use tests to find defects before a release. A test does not prove that the system has no defects. Use the smallest test that answers the question.

This project uses the ISTQB Foundation Level syllabus as a guide for test levels and test types. It uses Locust for Python performance tests. This is not a claim of ISTQB certification or formal compliance.

## Writing rules

Write test documents in ASD-STE100 Simplified Technical English (STE). STE is a controlled form of English for technical instructions.

- Write short sentences. Give one instruction in each sentence.
- Use active voice. State who or what performs the action.
- Use plain words. Define a technical term when you first use it.
- Use the same term for the same object in all test documents.
- Give exact commands, inputs, expected results, and pass conditions.
- Do not use idioms, marketing words, or vague words such as “fast” without a limit.
- Keep product names, command names, file paths, and API names exact.

These rules follow the project style guide and the ASD-STE100 writing rules. They do not replace the full ASD-STE100 dictionary.

## Test levels

A test level describes the part of the system that the test examines.

| Level | Scope | Project use |
|---|---|---|
| Component | One script, function, or configuration unit | Test the simulator, Cloud Function, and scripts when they exist. |
| Component integration | Interfaces between local components | Test the connection between ThingsBoard and PostgreSQL. |
| System | The complete local or test deployment | Test the local ThingsBoard stack and its data path. |
| System integration | Interfaces to external services | Test the edge broker, Pub/Sub, Cloud Function, and cloud ThingsBoard path. |
| Acceptance | The agreed project outcomes | Confirm the phase acceptance conditions in `docs/IMPLEMENTATION_PLAN.md`. |

## Test types

A test type describes the question that the test answers.

- **Functional tests** check what the system does. Example: a device sends a value, and the system stores the value.
- **Non-functional tests** check how well the system behaves. Example: the system handles a defined load within a response-time limit.
- **Regression tests** check that an existing behavior still works after a change.
- **Smoke tests** use a small load to check that the main path works.
- **Load tests** use an agreed normal or peak load. They check response time and errors.
- **Stress tests** use load above the agreed normal level. They find the limit and observe recovery.
- **Soak tests** use a sustained load for a long period. They find problems that appear with time, such as resource growth.

Do not call a port check a telemetry test. A port check shows only that a listener accepts a connection. A telemetry test must send a value and verify that the value reaches storage or an API response.

## Environments

### Host environment

The host environment is the local Docker Compose stack on a developer computer. It uses the published ports in `compose.yaml`.

Run `make test` after a local change. This target starts the local services, checks the database schema, web UI, MQTT listener, and REST API endpoint, then stops the containers. It keeps persistent volumes and data. It is a service smoke check. It does not verify telemetry storage.

Run `make test-functional` for functional checks. It starts the normal stack, checks web and API access, runs the tests, then stops the normal containers. It keeps persistent volumes and data. It also starts a temporary Compose stack to check database initialization, repeat startup, login, and MQTT telemetry storage. The test removes only its own containers and volumes. Set `TB_ADMIN_USER` and `TB_ADMIN_PASSWORD` and `TB_TENANT_USER` and `TB_TENANT_PASSWORD` when the defaults do not apply. Open a dashboard on the normal stack and check the demo data manually.

Run `make test-load` for a small HTTP performance smoke test. It uses one Locust user for ten seconds. By default, it starts the local stack and stops its containers after the test. Set `TB_BASE_URL` to test another approved host. It checks the web page and the protected REST health endpoint. The REST endpoint may return HTTP 401. That status confirms that the API route responds, but it does not confirm authentication.

Do not run a stress test against a shared or production system. Do not use real device tokens or personal data in a local test. The stress target blocks non-HTTPS URLs and localhost addresses. It cannot verify that an HTTPS hostname is an approved preproduction system. Check the target before you run the command.

### Preproduction environment

A preproduction environment is a separate test deployment that matches the planned production configuration. Use test accounts and test devices. Do not use the production database or production credentials.

Before a preproduction test:

1. Record the environment, image tags, VM size, and test data.
2. Define the expected load, duration, response-time limit, and error limit.
3. Confirm that the test owner approves the load and the time window.
4. Confirm that monitoring and a stop procedure are available.
5. Confirm that the target is not production.

Run the same functional smoke checks first. Then run the approved load test. Run stress and soak tests only after the normal-load test passes.

### Production environment

Do not run load or stress tests against production without written approval and an agreed test plan. Production tests can cause data loss, service interruption, or cloud cost. This project does not define a production load-test target.

## Current commands

Run commands from the project root.

```sh
make test
make test-simulator
make test-phase2
make test-functional
make test-load
```

The tests use Python. Functional tests use the `unittest` module, the standard library HTTP client, and Paho MQTT client. Load tests use Locust.

Pixi manages the Python environment for the simulator and tests. Add shared dependencies to the root `pixi.toml`. The lock file pins package versions and supports the listed platforms.

Run `make deps` to install the locked environment. Test targets use `pixi run --locked`. Pixi selects Python 3.13 from the project settings. Add more Pixi platforms only when you can test them.

The stress target has a safety gate. It requires an explicit approval variable and an explicit target URL. It rejects localhost URLs. The user must still confirm that the target is an approved preproduction host:

```sh
ALLOW_STRESS_TEST=yes TB_BASE_URL=https://approved-test.example make test-stress
```

Do not use the example URL. Replace it with the approved preproduction URL. The command does not create or select a cloud environment.

## Test design rules

- Give each test one clear objective.
- State the starting condition, input, expected result, and pass condition.
- Use a unique test value when a test checks stored telemetry.
- Check the result through an API or database query. Do not rely on a successful publish alone.
- Use unique device names and telemetry keys. The temporary stack test removes only its own volumes. Do not delete persistent local volumes to prepare a test.
- Set a timeout. A test must not wait forever.
- Make failure output show the failed check and useful service logs.
- Use fixed image versions. Record tool versions in the test result.
- Keep secrets in environment variables or a secret store. Do not put secrets in test files or logs.
- Run a test twice when repeatability is part of the requirement.
- Record what the test did not check.

## Performance rules

A performance test needs a defined load profile. Record the number of users or requests, duration, target, and environment. Use checks for correctness and thresholds for limits.

Do not invent a service-level objective (SLO). An SLO is an agreed reliability target. The project owner must approve the target before a performance result can pass or fail against it.

The load smoke test allows an HTTP failure rate below 1% and a 95th percentile response time below 2 seconds. It does not run the functional tests. Run `make test-functional` separately. These limits are local defaults, not production SLOs.

The stress test uses 20 concurrent users for two minutes. It uses the same failure and response-time limits. It is a starting profile, not a capacity claim. Change the profile only after the test owner approves the load and the target.

## Results

Record these items for each test run:

- Date, operator, environment, and command.
- Image and tool versions.
- Test data and load profile.
- Checks, thresholds, result, and failure output.
- Limits of the test and any follow-up work.

Do not report “all tests pass” when only a smoke check ran. Name the checks that ran.

## Planned tests

The following tests are not implemented yet:

- Performance load profiles for a measured normal load and long soak duration.
- Edge bridge `TokenCache` and `publish_to_pubsub` unit tests.
- Local Pub/Sub emulator integration tests.
- Cloud Function edge-case tests (`bool`, negative `ts`, `nan`/`inf`, bad token JSON, missing `TB_BASE_URL`).
- Automated tests for `scripts/deploy`.
- Preproduction load, stress, and soak profiles with approved limits.
- Backup restore and service-recovery tests.

Add these tests in the phase that introduces the related component. Do not mark a planned test as complete.

## References

- [ISTQB Foundation Level Syllabus v4.0.1](https://istqb.org/wp-content/uploads/2024/11/ISTQB_CTFL_Syllabus_v4.0.1.pdf): test levels, test types, and the limits of testing.
- [Pixi manifest](https://pixi.prefix.dev/latest/reference/pixi_manifest/): define environments, dependencies, tasks, and supported platforms.
- [Locust headless mode](https://docs.locust.io/en/2.44.4/running-without-web-ui.html): set user count, spawn rate, run time, and failure exit code.
- [ASD-STE100 information](https://www.asd-ste100.org/about_STE.html): writing rules and controlled dictionary.
