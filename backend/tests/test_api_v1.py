"""/api/v1 over HTTP: lanes, telemetry, the limits in front of every route, and life without PostgreSQL."""

from __future__ import annotations

import dataclasses
import json
import logging
import re
import time
import unittest
from typing import Any
from unittest import mock

from fastapi.testclient import TestClient

from backend.api.app import create_app
from backend.api.guard import JsonLines, RateLimit, configure_logging
from backend.config import Settings
from backend.tests.db_support import DatabaseCase, Recording
from backend.tests.support import local_client, offline_settings, query, store

HERE = "http://127.0.0.1:8765"
LANE = {"lane": 1, "state": "running", "status": "operational", "contacts": {"table.switch_ts1": False}, "drives": {"sweep": True}}


def client(settings: Settings, host: str = "127.0.0.1", url: str = HERE) -> TestClient:
    return TestClient(create_app(settings=settings, store=store()), base_url=url, client=(host, 50000))


class WithoutDatabaseTest(unittest.TestCase):
    """PostgreSQL configured but not running, as on a computer where nobody started Docker."""

    def setUp(self) -> None:
        self.settings = dataclasses.replace(offline_settings(), database_url="postgresql://nobody@127.0.0.1:1/none", reader_password="x")
        self.http = client(self.settings)

    def test_the_present_state_needs_no_database(self) -> None:
        self.assertEqual(self.http.get("/api/v1/lanes").json()["freshness"]["source"], "none")
        r = Recording()
        r.add(3, 1, "fault", code="J1")
        reply = self.http.post("/api/v1/telemetry", json=r.batch(lanes=[LANE | {"status": "fault", "display": "J1"}]))
        self.assertEqual(reply.json(), {"accepted": 1, "rejected": 0, "storage": "queued", "reasons": []})
        body = self.http.get("/api/v1/lanes/1/status").json()
        self.assertEqual((body["freshness"]["source"], body["freshness"]["stale"], body["lane"]["now"]["display"]), ("live", False, "J1"))
        self.assertEqual(len(self.http.get("/api/v1/lanes").json()["lanes"]), 4)
        sensors = {s["sensor_id"]: s["closed"] for s in self.http.get("/api/v1/lanes/1/sensors").json()["sensors"]}
        self.assertEqual((sensors["table.switch_ts1"], sensors["sweep.switch_g"]), (False, None))

    def test_the_past_says_that_it_is_unavailable(self) -> None:
        for path in ("faults", "maintenance"):
            reply = self.http.get(f"/api/v1/lanes/2/{path}")
            self.assertEqual((reply.status_code, reply.headers["retry-after"]), (503, "5"))
        self.assertEqual(self.http.get("/api/v1/lanes/2/sensors").status_code, 503)

    def test_telemetry_and_health_stay_quick(self) -> None:
        self.http.get("/health")
        slowest = 0.0
        for second in range(1, 31):
            r = Recording()
            r.add(second, 1, "fault", code="J1")
            begin = time.perf_counter()
            self.assertEqual(self.http.post("/api/v1/telemetry", json=r.batch()).status_code, 200)
            slowest = max(slowest, time.perf_counter() - begin)
        self.assertLess(slowest, 0.25)
        begin = time.perf_counter()
        body = self.http.get("/health").json()
        self.assertLess(time.perf_counter() - begin, 0.5)
        self.assertEqual((body["status"], body["database"]["up"]), ("degraded", False))
        self.assertIn("refused", body["database"]["problem"])

    def test_the_assistant_still_answers(self) -> None:
        self.assertEqual(self.http.post("/assistant/query", json=query("What does J1 mean?")).status_code, 200)


@mock.patch("backend.api.app.configure_logging", new=lambda: None)
class WithDatabaseTest(DatabaseCase):
    def test_what_the_game_reports_can_be_read_back(self) -> None:
        with client(self.settings) as http:
            r = Recording()
            r.add(0, 3, "snapshot", contacts={"table.switch_ts1": False, "table.switch_a": True})
            r.add(4, 3, "contact", component_id="table.switch_ts1", closed=True)
            r.add(4, 3, "state", **{"from": "running", "to": "stopped_fault"})
            r.add(4, 3, "fault", code="J1")
            r.add(5, 3, "fault", code="J1", cause_id="foreign_object")
            r.add(6, 3, "contact", component_id="table.swing_shaft", closed=True)
            reply = http.post("/api/v1/telemetry", json=r.batch()).json()
            self.assertEqual((reply["accepted"], reply["rejected"], reply["storage"]), (4, 2, "queued"))
            self.assertIn("cause_id: Extra inputs are not permitted", reply["reasons"])
            self._wait(http, 5)
            faults = http.get("/api/v1/lanes/3/faults").json()
            self.assertEqual([(f["code"], f["sim_ms"], f["document_id"], f["resolved_at"]) for f in faults["faults"]],
                             [("J1", 4000, "GS-TS-47-902739-000", None)])
            self.assertEqual(http.get("/api/v1/lanes/2/faults").json()["faults"], [])
            sensors = {s["sensor_id"]: (s["closed"], s["changes"]) for s in http.get("/api/v1/lanes/3/sensors").json()["sensors"]}
            self.assertEqual((sensors["table.switch_ts1"], sensors["table.switch_a"], sensors["sweep.switch_g"]), ((True, 1), (True, 0), (None, None)))
            self.assertEqual(http.get("/api/v1/lanes/3/maintenance").json(), {"lane_id": 3, "records": [], "more": False})
            self.assertEqual(http.get("/health").json()["database"], {"up": True})
        # A new service with nothing live answers from the history and says so.
        with client(self.settings) as http:
            body = http.get("/api/v1/lanes/3/status").json()
            self.assertEqual((body["freshness"]["source"], body["freshness"]["stale"], body["lane"]["last_state"], body["lane"]["now"]),
                             ("history", True, "stopped_fault", None))

    def _wait(self, http: TestClient, rows: int) -> None:
        for _ in range(100):
            if http.get("/health").json()["telemetry"]["written"] >= rows:
                return
            time.sleep(0.05)
        self.fail("the telemetry never reached PostgreSQL")


class GuardTest(unittest.TestCase):
    def test_parameters_are_validated(self) -> None:
        http = client(offline_settings())
        for path in ("/api/v1/lanes/0/status", "/api/v1/lanes/5/status", "/api/v1/lanes/x/faults", "/api/v1/lanes/1/faults?limit=0",
                     "/api/v1/lanes/1/faults?limit=1000", "/api/v1/lanes/1/faults?code=%27%20OR%201", "/api/v1/lanes/1/maintenance?component_id=X"):
            with self.subTest(path=path):
                self.assertEqual(http.get(path).status_code, 422)
        self.assertEqual(http.post("/api/v1/telemetry", json={"session": {}}).status_code, 422)

    def test_other_computers_need_the_token(self) -> None:
        settings = dataclasses.replace(offline_settings(), api_token="s3cret-token")
        away = client(settings, host="192.168.1.20")
        self.assertEqual(away.get("/api/v1/lanes").status_code, 401)
        self.assertEqual(away.get("/api/v1/lanes", headers={"Authorization": "Bearer wrong"}).status_code, 401)
        self.assertEqual(away.get("/api/v1/lanes", headers={"Authorization": "Bearer s3cret-token"}).status_code, 200)
        self.assertEqual(client(offline_settings(), host="192.168.1.20").get("/api/v1/lanes", headers={"Authorization": "Bearer "}).status_code, 401)
        # A web page that points its own name at this computer.
        self.assertEqual(client(settings, url="http://evil.example:8765").get("/api/v1/lanes").status_code, 401)
        bridge = dataclasses.replace(settings, trusted_networks=("172.28.0.0/16",))
        self.assertEqual(client(bridge, host="172.28.0.1").get("/api/v1/lanes").status_code, 200)
        self.assertEqual(client(bridge, host="172.29.0.1").get("/api/v1/lanes").status_code, 401)

    def test_no_route_is_left_open(self) -> None:
        """Every route of the service, the older ones and /health too, asked by a stranger and by a web page that borrows this computer's address."""
        app = create_app(settings=dataclasses.replace(offline_settings(), api_token="s3cret-token"), store=store())
        routes = [(method.upper(), path) for path, methods in app.openapi()["paths"].items() for method in methods]
        self.assertGreaterEqual(len(routes), 15)
        self.assertLessEqual({("POST", "/assistant/query"), ("GET", "/fault_facts/{code}"), ("GET", "/health"), ("POST", "/api/v1/chat/stream")}, set(routes))
        stranger = TestClient(app, base_url=HERE, client=("192.168.1.20", 50000))
        borrowed = TestClient(app, base_url="http://evil.example:8765", client=("127.0.0.1", 50000))
        for method, path in routes:
            for name, http in (("stranger", stranger), ("borrowed", borrowed)):
                with self.subTest(method=method, path=path, caller=name):
                    self.assertEqual(http.request(method, re.sub(r"\{\w+\}", "1", path), json={}).status_code, 401)

    def test_the_older_question_route_keeps_the_pace_of_questions(self) -> None:
        http = client(dataclasses.replace(offline_settings(), chats_per_minute=30))
        codes = [http.post("/assistant/query", json=query("What does J1 mean?")).status_code for _ in range(8)]
        self.assertEqual(codes[:5], [200] * 5)
        self.assertIn(429, codes)

    def test_a_flood_is_slowed_down(self) -> None:
        http = client(dataclasses.replace(offline_settings(), requests_per_minute=60))
        codes = [http.get("/api/v1/lanes").status_code for _ in range(14)]
        self.assertEqual(codes[:10], [200] * 10)
        self.assertIn(429, codes)
        self.assertGreaterEqual(int(http.get("/api/v1/lanes").headers["retry-after"]), 1)

    def test_the_bucket_refills_evenly(self) -> None:
        clock = [0.0]
        limit = RateLimit(60, clock=lambda: clock[0])
        self.assertEqual([limit.wait_for("a") for _ in range(10)], [0.0] * 10)
        self.assertAlmostEqual(limit.wait_for("a"), 1.0)
        self.assertEqual(limit.wait_for("b"), 0.0, "one caller does not use up another's share")
        clock[0] = 1.01
        self.assertEqual(limit.wait_for("a"), 0.0)
        for n in range(2000):
            limit.wait_for(str(n))
        self.assertLessEqual(len(limit._callers), limit.CALLERS)

    def test_oversized_bodies_are_refused(self) -> None:
        http = client(offline_settings())
        self.assertEqual(http.post("/api/v1/telemetry", content=b"x" * 1_000_001, headers={"content-type": "application/json"}).status_code, 413)

        def chunks() -> Any:
            for _ in range(20):
                yield b"x" * 100_000

        self.assertGreaterEqual(http.post("/api/v1/telemetry", content=chunks(), headers={"content-type": "application/json"}).status_code, 400)

    def test_a_slow_route_ends_at_the_deadline(self) -> None:
        app = create_app(settings=dataclasses.replace(offline_settings(), request_timeout_s=0.2), store=store())

        @app.get("/slow")
        def slow() -> str:
            time.sleep(0.6)
            return "late"

        begin = time.perf_counter()
        reply = local_client(app).get("/slow")
        self.assertEqual(reply.status_code, 504)
        self.assertLess(time.perf_counter() - begin, 0.7)

    def test_one_json_line_for_each_request_without_the_question(self) -> None:
        http = client(offline_settings())
        with self.assertLogs("bowlingsim.backend.request", "INFO") as logs:
            reply = http.get("/api/v1/lanes/1/faults?code=J1", headers={"X-Request-ID": "abcdef123456"})
        self.assertEqual(reply.headers["x-request-id"], "abcdef123456")
        line = json.loads(JsonLines().format(logs.records[0]))
        self.assertEqual((line["path"], line["status"], line["client"], line["request_id"]), ("/api/v1/lanes/{lane_id}/faults", 503, "local", "abcdef123456"))
        self.assertNotIn("J1", json.dumps(line))
        self.assertGreater(line["ms"], 0)

    def test_the_line_of_uvicorn_with_the_query_string_is_switched_off(self) -> None:
        access = logging.getLogger("uvicorn.access")
        self.addCleanup(setattr, access, "disabled", access.disabled)
        access.disabled = False
        configure_logging()
        self.assertTrue(access.disabled)

    def test_the_documentation_lists_every_route(self) -> None:
        paths = client(offline_settings()).get("/openapi.json").json()["paths"]
        self.assertLessEqual({"/health", "/api/v1/lanes", "/api/v1/lanes/{lane_id}/status", "/api/v1/lanes/{lane_id}/sensors", "/api/v1/lanes/{lane_id}/faults",
                              "/api/v1/lanes/{lane_id}/maintenance", "/api/v1/telemetry"}, set(paths))


logging.getLogger("bowlingsim.backend.request").setLevel(logging.INFO)

if __name__ == "__main__":
    unittest.main()
