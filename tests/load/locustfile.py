import logging

from locust import HttpUser, between, events, task


class ThingsBoardUser(HttpUser):
    wait_time = between(0.5, 1.5)

    @task(3)
    def web_ui(self):
        with self.client.get("/", name="web UI", catch_response=True) as response:
            if response.status_code != 200:
                response.failure(f"web UI returned HTTP {response.status_code}")

    @task
    def rest_health_route(self):
        # HTTP 401 is expected because this endpoint requires authentication.
        with self.client.get(
            "/api/health", name="REST health route", catch_response=True
        ) as response:
            if response.status_code in (200, 401):
                response.success()
            else:
                response.failure(f"REST health route returned HTTP {response.status_code}")


@events.quitting.add_listener
def check_result(environment, **_kwargs):
    stats = environment.stats.total
    if stats.num_requests == 0:
        logging.error("Test failed: no requests completed")
        environment.process_exit_code = 1
    elif stats.fail_ratio > 0.01:
        logging.error("Test failed: request failure rate is greater than 1%%")
        environment.process_exit_code = 1
    elif stats.get_response_time_percentile(0.95) > 2000:
        logging.error("Test failed: p95 response time is greater than 2000 ms")
        environment.process_exit_code = 1
