"""Measures how fast a running backend answers. It only reads.

    python -m backend.evaluation.service_times [--url http://127.0.0.1:8765] [--each 100] [--at-once 4] [--out times.json]

"At once" is the number of callers that ask at the same moment. The limits for each caller stay in force,
so a run that would exceed them waits as it is told to.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
import time
from collections import Counter
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

import httpx

ROUTES = {
    "/health": "/health", "/api/v1/lanes": "/api/v1/lanes", "/api/v1/lanes/{id}/status": "/api/v1/lanes/1/status", "/api/v1/lanes/{id}/sensors": "/api/v1/lanes/1/sensors",
    "/api/v1/lanes/{id}/faults": "/api/v1/lanes/1/faults", "/api/v1/lanes/{id}/maintenance": "/api/v1/lanes/1/maintenance",
    "/api/v1/documents/search": "/api/v1/documents/search?q=The+pin+elevator+never+stops", "/api/v1/documents/{id}/pages/{page}": "/api/v1/documents/bb_osm_47_902735_000/pages/2-13",
}  # fmt: skip


def ask(client: httpx.Client, path: str) -> tuple[float, int]:
    while True:
        began = time.perf_counter()
        answer = client.get(path)
        took = 1000.0 * (time.perf_counter() - began)
        if answer.status_code != 429:
            return took, answer.status_code
        time.sleep(float(answer.headers.get("Retry-After", "1")))


def measure(url: str, each: int, at_once: int) -> dict[str, Any]:
    result: dict[str, Any] = {}
    with httpx.Client(base_url=url, timeout=30.0, limits=httpx.Limits(max_keepalive_connections=at_once)) as client, ThreadPoolExecutor(at_once) as callers:
        for name, path in ROUTES.items():
            ask(client, path)
            answers = list(callers.map(lambda _, path=path: ask(client, path), range(each)))
            times = sorted(took for took, _ in answers)
            result[name] = {"median_ms": round(statistics.median(times), 1), "p95_ms": round(times[max(0, -(-95 * len(times) // 100) - 1)], 1), "slowest_ms": round(times[-1], 1), "status": dict(Counter(status for _, status in answers))}
    return result


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--url", default="http://127.0.0.1:8765")
    parser.add_argument("--each", type=int, default=100, help="requests for each route")
    parser.add_argument("--at-once", type=int, default=1, help="callers at the same moment")
    parser.add_argument("--out", type=Path)
    options = parser.parse_args(argv)
    result = {"url": options.url, "each": options.each, "at_once": options.at_once, "routes": measure(options.url, options.each, options.at_once)}
    for name, times in result["routes"].items():
        print(f"{name:42} median {times['median_ms']:7.1f} ms   p95 {times['p95_ms']:7.1f} ms   slowest {times['slowest_ms']:7.1f} ms   {times['status']}")
    if options.out:
        options.out.write_text(json.dumps(result, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
