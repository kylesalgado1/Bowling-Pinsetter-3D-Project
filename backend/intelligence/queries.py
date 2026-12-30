"""The only SQL the assistant can cause to run.

Each tool is one fixed statement on the read-only ``assistant`` schema with a Pydantic model for its
parameters. A language model may ask for a tool by name. It never writes SQL, and a parameter that
fails its check runs nothing. Three more limits sit below this file: the reader role has no rights
on any table, its statements end after two seconds, and no query returns more than MAX_ROWS rows.
"""

from __future__ import annotations

import json
import time
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from psycopg.rows import dict_row
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, ValidationError

from backend.db.database import Database
from backend.db.migrate import LANES
from backend.schemas.models import COMPONENT_ID_PATTERN, ERROR_CODE_PATTERN

MAX_ROWS = 200

LaneId = Annotated[int, Field(ge=1, le=LANES)]
Limit = Annotated[int, Field(ge=1, le=MAX_ROWS)]
Code = Annotated[str, Field(pattern=ERROR_CODE_PATTERN)]
Component = Annotated[str, Field(pattern=COMPONENT_ID_PATTERN)]


class Params(BaseModel):
    model_config = ConfigDict(extra="forbid")


class LaneParams(Params):
    lane_id: LaneId


class HistoryParams(Params):
    """Every filter is optional. Without a session and a period the whole kept history counts."""

    lane_id: LaneId | None = None
    session_id: UUID | None = None
    since: AwareDatetime | None = None
    until: AwareDatetime | None = None


class FaultParams(HistoryParams):
    code: Code | None = None
    open_only: bool = False
    limit: Limit = 10


class CountParams(HistoryParams):
    code: Code | None = None


class SensorParams(LaneParams):
    session_id: UUID | None = None
    sensor_id: Component | None = None
    limit: Limit = 40


class ChangeParams(SensorParams):
    since: AwareDatetime | None = None
    until: AwareDatetime | None = None


class BeforeStopParams(LaneParams):
    session_id: UUID | None = None
    # The last stop with a code or within a period, instead of the very last one.
    code: Code | None = None
    since: AwareDatetime | None = None
    until: AwareDatetime | None = None
    seconds: Annotated[float, Field(gt=0.0, le=120.0)] = 12.0
    limit: Limit = 60


class MaintenanceParams(HistoryParams):
    component_id: Component | None = None
    code: Code | None = None
    kind: Literal["step", "restart_test"] | None = None
    limit: Limit = 20


class ComponentParams(HistoryParams):
    component_id: Component | None = None


class EventParams(HistoryParams):
    # Only when a machine went out of service, and by whom: "Stopped by the CPU", "Stopped by the mechanic".
    stopped_only: bool = False
    limit: Limit = 40


@dataclass(frozen=True)
class Tool:
    name: str
    description: str
    params: type[Params]
    sql: str


@dataclass(frozen=True)
class Result:
    """Rows with everything needed to say where they came from."""

    tool: str
    params: dict[str, Any]
    rows: list[dict[str, Any]] = field(default_factory=list)
    truncated: bool = False
    elapsed_ms: float = 0.0

    def plain(self) -> dict[str, Any]:
        """JSON types only."""
        return dict(json.loads(json.dumps(
            {"tool": self.tool, "params": self.params, "rows": self.rows, "truncated": self.truncated}, default=_plain)))


def _plain(value: Any) -> Any:
    if isinstance(value, datetime):
        return value.isoformat(timespec="seconds")
    if isinstance(value, UUID):
        return str(value)
    return float(value)  # numeric


class UnknownTool(ValueError):
    pass


class BadParameters(ValueError):
    pass


# A lane, a session and a period in one place. NULL means "any".
_SCOPE = """(%(lane_id)s::int IS NULL OR {t}.lane_id = %(lane_id)s::int)
  AND (%(session_id)s::uuid IS NULL OR {t}.session_id = %(session_id)s::uuid)
  AND (%(since)s::timestamptz IS NULL OR {t}.recorded_at >= %(since)s::timestamptz)
  AND (%(until)s::timestamptz IS NULL OR {t}.recorded_at < %(until)s::timestamptz)"""
# Whole sessions that ran in the period, for figures that need all of a session's time.
_SESSIONS = """(%(session_id)s::uuid IS NULL OR s.session_id = %(session_id)s::uuid)
  AND (%(since)s::timestamptz IS NULL OR s.last_seen >= %(since)s::timestamptz) AND (%(until)s::timestamptz IS NULL OR s.started_at < %(until)s::timestamptz)"""


def _scope(table: str) -> str:
    return _SCOPE.format(t=table)


TOOLS: dict[str, Tool] = {tool.name: tool for tool in (
    Tool("faults", "The stops with an error code, newest first: when, which lane, which code, and when it was proven repaired.", FaultParams, f"""
WITH chosen AS (
    SELECT f.* FROM assistant.faults f
    WHERE {_scope('f')}
      AND (%(code)s::text IS NULL OR f.code = %(code)s::text)
      AND (NOT %(open_only)s::boolean OR f.resolved_at IS NULL)
    ORDER BY f.recorded_at DESC, f.event_id DESC
    LIMIT %(limit)s::int
)
SELECT f.session_id, f.lane_id, f.code, f.title, f.sim_ms, f.recorded_at, f.resolved_at, f.resolved_sim_ms, f.document_id, f.page, f.section, f.pdf_page,
       EXISTS (SELECT 1 FROM assistant.faults o WHERE o.session_id = f.session_id AND o.lane_id = f.lane_id AND o.sim_ms > f.sim_ms AND o.sim_ms < f.resolved_sim_ms) AS stopped_between
FROM chosen f
ORDER BY f.recorded_at DESC, f.event_id DESC"""),
    Tool("fault_counts", "How many stops each lane had with each error code.", CountParams, f"""
SELECT f.lane_id, f.code, f.title, count(*) AS stops, count(*) FILTER (WHERE f.resolved_at IS NULL) AS still_open,
       min(f.recorded_at) AS first_at, max(f.recorded_at) AS last_at, count(DISTINCT f.session_id) AS sessions
FROM assistant.faults f
WHERE {_scope('f')} AND (%(code)s::text IS NULL OR f.code = %(code)s::text)
GROUP BY f.lane_id, f.code, f.title
ORDER BY stops DESC, f.lane_id, f.code
LIMIT {MAX_ROWS}"""),
    Tool("recurring_faults", "Error codes that came back on the same lane, and how often.", HistoryParams, f"""
WITH per_code AS (
    SELECT f.lane_id, f.code, count(*) AS n FROM assistant.faults f WHERE {_scope('f')} GROUP BY f.lane_id, f.code
)
SELECT l.lane_id, coalesce(sum(p.n), 0)::int AS stops, count(p.code)::int AS different_codes,
       coalesce(sum(p.n - 1), 0)::int AS repeats, (array_agg(p.code ORDER BY p.n DESC, p.code) FILTER (WHERE p.code IS NOT NULL))[1] AS most_common_code,
       coalesce(max(p.n), 0)::int AS most_common_stops
FROM assistant.lanes l LEFT JOIN per_code p USING (lane_id)
WHERE %(lane_id)s::int IS NULL OR l.lane_id = %(lane_id)s::int
GROUP BY l.lane_id
ORDER BY repeats DESC, stops DESC, l.lane_id
LIMIT {MAX_ROWS}"""),
    Tool("before_stop", "One lane: every switch and motor change in the seconds before its last stop, or before its last stop with one code.", BeforeStopParams, f"""
WITH stop AS (
    SELECT s.session_id, s.event_id, s.sim_ms, s.recorded_at, s.to_state, s.to_name
    FROM assistant.state_changes s
    WHERE s.stopped AND s.to_state <> 'clearing' AND {_scope('s')}
      AND (%(code)s::text IS NULL OR EXISTS (SELECT 1 FROM assistant.faults f WHERE f.session_id = s.session_id AND f.lane_id = s.lane_id AND f.code = %(code)s::text
                                             AND f.sim_ms BETWEEN s.sim_ms - 250 AND s.sim_ms + 250))
    ORDER BY s.recorded_at DESC, s.event_id DESC
    LIMIT 1
), entries AS (
    SELECT c.session_id, c.event_id, 'contact' AS kind, c.sensor_id AS subject, c.short_name AS name, CASE WHEN c.closed THEN 'closed' ELSE 'opened' END AS what, c.sim_ms
    FROM assistant.contact_changes c JOIN stop USING (session_id) WHERE c.lane_id = %(lane_id)s::int
    UNION ALL
    SELECT d.session_id, d.event_id, 'drive', d.component_id, d.display_name, CASE WHEN d.running THEN 'started' ELSE 'stopped' END, d.sim_ms
    FROM assistant.drives d JOIN stop USING (session_id) WHERE d.lane_id = %(lane_id)s::int
    UNION ALL
    SELECT m.session_id, m.event_id, 'state', m.to_state, m.to_name, 'entered', m.sim_ms
    FROM assistant.state_changes m JOIN stop USING (session_id) WHERE m.lane_id = %(lane_id)s::int
    UNION ALL
    SELECT f.session_id, f.event_id, 'fault', f.code, f.title, 'displayed', f.sim_ms
    FROM assistant.faults f JOIN stop USING (session_id) WHERE f.lane_id = %(lane_id)s::int
), newest AS (
    SELECT e.kind, e.subject, e.name, e.what, e.sim_ms, e.event_id, stop.sim_ms AS stop_ms, stop.to_name AS stop_state, stop.recorded_at AS stop_at,
           round((e.sim_ms - stop.sim_ms) / 1000.0, 2) AS seconds_from_stop
    FROM entries e JOIN stop USING (session_id)
    WHERE e.sim_ms BETWEEN stop.sim_ms - (%(seconds)s::float8 * 1000)::bigint AND stop.sim_ms + 250
    ORDER BY e.sim_ms DESC, e.event_id DESC
    LIMIT %(limit)s::int
)
SELECT kind, subject, name, what, sim_ms, seconds_from_stop, stop_ms, stop_state, stop_at FROM newest ORDER BY sim_ms, event_id"""),
    Tool("contact_activity", "One lane: every switch, whether it is open or closed now and at the last stop, how often it changed and how long before the last stop it last did.", SensorParams, """
WITH chosen AS (
    SELECT s.session_id, s.last_sim_ms FROM assistant.sessions s
    WHERE (%(session_id)s::uuid IS NULL OR s.session_id = %(session_id)s::uuid)
      AND EXISTS (SELECT 1 FROM assistant.contact_changes c WHERE c.session_id = s.session_id AND c.lane_id = %(lane_id)s::int)
    ORDER BY s.last_seen DESC LIMIT 1
), stop AS (
    SELECT max(m.sim_ms) AS ms FROM assistant.state_changes m JOIN chosen USING (session_id)
    WHERE m.lane_id = %(lane_id)s::int AND m.stopped AND m.to_state <> 'clearing'
), latest AS (
    SELECT DISTINCT ON (c.sensor_id) c.sensor_id, c.closed, c.sim_ms, c.recorded_at
    FROM assistant.contact_changes c JOIN chosen USING (session_id)
    WHERE c.lane_id = %(lane_id)s::int ORDER BY c.sensor_id, c.sim_ms DESC, c.event_id DESC
), totals AS (
    SELECT c.sensor_id, count(*) - 1 AS changes, max(c.sim_ms) FILTER (WHERE stop.ms IS NULL OR c.sim_ms <= stop.ms) AS before_stop_ms,
           (array_agg(c.closed ORDER BY c.sim_ms DESC, c.event_id DESC) FILTER (WHERE c.sim_ms <= stop.ms))[1] AS closed_at_stop
    FROM assistant.contact_changes c JOIN chosen USING (session_id) CROSS JOIN stop
    WHERE c.lane_id = %(lane_id)s::int GROUP BY c.sensor_id
)
SELECT s.sensor_id, s.short_name, s.display_name, s.detects, s.document_id, s.page, l.closed, l.sim_ms AS changed_ms, l.recorded_at AS changed_at,
       t.changes, stop.ms AS stop_ms, round((stop.ms - t.before_stop_ms) / 1000.0, 2) AS seconds_quiet_before_stop, t.closed_at_stop
FROM latest l JOIN totals t USING (sensor_id) JOIN assistant.sensors s USING (sensor_id) CROSS JOIN stop
WHERE %(sensor_id)s::text IS NULL OR s.sensor_id = %(sensor_id)s::text
ORDER BY s.sensor_id
LIMIT %(limit)s::int"""),
    Tool("contact_history", "One lane: the single openings and closings of its switches, or of one switch, with their times.", ChangeParams, f"""
SELECT c.session_id, c.sensor_id, c.short_name, c.closed, c.sim_ms, c.recorded_at
FROM assistant.contact_changes c
WHERE {_scope('c')}
  AND (%(sensor_id)s::text IS NULL OR c.sensor_id = %(sensor_id)s::text)
ORDER BY c.recorded_at DESC, c.event_id DESC
LIMIT %(limit)s::int"""),
    Tool("maintenance", "The repair steps that were done, each with the restart test that followed, and the restart tests with their results, newest first.", MaintenanceParams, f"""
WITH chosen AS (
    SELECT m.* FROM assistant.maintenance m
    WHERE {_scope('m')}
      AND (%(component_id)s::text IS NULL OR m.component_id = %(component_id)s::text)
      AND (%(code)s::text IS NULL OR m.code = %(code)s::text)
      AND (%(kind)s::text IS NULL OR m.kind = %(kind)s::text)
    ORDER BY m.recorded_at DESC, m.event_id DESC
    LIMIT %(limit)s::int
)
SELECT m.session_id, m.lane_id, m.kind, m.code, m.procedure_id, m.step_id, m.component_id, m.display_name, m.result, m.sim_ms, m.recorded_at,
       t.result AS next_test, t.sim_ms AS next_test_ms, t.recorded_at AS next_test_at
FROM chosen m LEFT JOIN LATERAL (
    SELECT n.result, n.sim_ms, n.recorded_at FROM assistant.maintenance n
    WHERE m.kind = 'step' AND n.kind = 'restart_test' AND n.lane_id = m.lane_id AND n.recorded_at >= m.recorded_at AND n.session_id = m.session_id AND n.code = m.code AND n.sim_ms >= m.sim_ms
    ORDER BY n.sim_ms, n.event_id LIMIT 1
) t ON true
ORDER BY m.recorded_at DESC, m.event_id DESC"""),
    Tool("cycle_times", "How long the machine cycles of each lane took: the last one, the average, the median and the longest, how many there were and how many were cut short.", HistoryParams, f"""
SELECT c.lane_id, count(*) FILTER (WHERE c.completed) AS cycles, round(avg(c.duration_ms) FILTER (WHERE c.completed)) AS mean_ms,
       round((percentile_cont(0.5) WITHIN GROUP (ORDER BY c.duration_ms) FILTER (WHERE c.completed))::numeric) AS median_ms,
       max(c.duration_ms) FILTER (WHERE c.completed) AS longest_ms, count(*) FILTER (WHERE NOT c.completed) AS cut_short,
       (array_agg(c.recorded_at ORDER BY c.duration_ms DESC, c.recorded_at DESC, c.event_id DESC) FILTER (WHERE c.completed))[1] AS longest_at,
       (array_agg(c.duration_ms ORDER BY c.recorded_at DESC, c.event_id DESC) FILTER (WHERE c.completed))[1] AS last_ms, max(c.recorded_at) FILTER (WHERE c.completed) AS last_at
FROM assistant.cycles c
WHERE {_scope('c')}
GROUP BY c.lane_id
ORDER BY mean_ms DESC NULLS LAST, c.lane_id
LIMIT {MAX_ROWS}"""),
    Tool("reliability", "Per lane: share of the time in service, number of stops, stops per 100 cycles, and the average and the longest time to a proven repair.", HistoryParams, f"""
WITH chosen AS (
    SELECT s.session_id, s.last_sim_ms FROM assistant.sessions s WHERE {_SESSIONS}
), changes AS (
    SELECT m.lane_id, m.session_id, m.sim_ms, m.stopped, lead(m.sim_ms) OVER w AS next_ms, lag(m.stopped) OVER w AS was_stopped
    FROM assistant.state_changes m JOIN chosen USING (session_id)
    WINDOW w AS (PARTITION BY m.session_id, m.lane_id ORDER BY m.sim_ms, m.event_id)
), down AS (
    SELECT c.lane_id, sum(greatest(0, coalesce(c.next_ms, s.last_sim_ms) - c.sim_ms)) FILTER (WHERE c.stopped) AS ms,
           count(*) FILTER (WHERE c.stopped AND NOT coalesce(c.was_stopped, false)) AS times
    FROM changes c JOIN chosen s USING (session_id) GROUP BY c.lane_id
), up AS (SELECT coalesce(sum(last_sim_ms), 0) AS ms, count(*) AS sessions FROM chosen
), cycles AS (SELECT c.lane_id, count(*) FILTER (WHERE c.completed) AS n FROM assistant.cycles c JOIN chosen USING (session_id) GROUP BY c.lane_id
), stops AS (
    -- A test that only came after the lane had run and stopped again does not tell how long the repair of the earlier stop took.
    SELECT n.*, n.took_ms IS NOT NULL AND (n.next_ms IS NULL OR n.sim_ms + n.took_ms <= n.next_ms) AS timed FROM (
        SELECT f.lane_id, f.code, f.sim_ms, f.recorded_at, f.event_id, f.resolved_sim_ms - f.sim_ms AS took_ms,
               min(f.sim_ms) OVER (PARTITION BY f.session_id, f.lane_id ORDER BY f.sim_ms RANGE BETWEEN 1 FOLLOWING AND UNBOUNDED FOLLOWING) AS next_ms
        FROM assistant.faults f JOIN chosen USING (session_id)
    ) n
), faults AS (
    SELECT lane_id, count(*) AS n, count(took_ms) AS repaired, count(*) FILTER (WHERE timed) AS timed, avg(took_ms) FILTER (WHERE timed) AS repair_ms, max(took_ms) FILTER (WHERE timed) AS longest_ms,
           (array_agg(code ORDER BY took_ms DESC, recorded_at DESC, event_id DESC) FILTER (WHERE timed))[1] AS longest_code,
           (array_agg(recorded_at ORDER BY took_ms DESC, recorded_at DESC, event_id DESC) FILTER (WHERE timed))[1] AS longest_at
    FROM stops GROUP BY lane_id
)
SELECT l.lane_id, up.sessions, coalesce(cycles.n, 0) AS cycles, coalesce(faults.n, 0) AS stops_with_code, coalesce(faults.repaired, 0) AS repaired,
       round(100.0 * coalesce(faults.n, 0) / nullif(cycles.n, 0), 1) AS stops_per_100_cycles,
       round(up.ms / 3600000.0, 2) AS simulated_hours, coalesce(down.times, 0) AS times_out_of_service,
       round(100.0 * (1 - coalesce(down.ms, 0) / nullif(up.ms, 0)), 1) AS percent_in_service, coalesce(faults.timed, 0) AS timed_repairs, round(faults.repair_ms / 1000.0, 1) AS mean_repair_s,
       round(faults.longest_ms / 1000.0, 1) AS longest_repair_s, faults.longest_code AS longest_repair_code, faults.longest_at AS longest_repair_at
FROM assistant.lanes l CROSS JOIN up LEFT JOIN down USING (lane_id) LEFT JOIN cycles USING (lane_id) LEFT JOIN faults USING (lane_id)
WHERE %(lane_id)s::int IS NULL OR l.lane_id = %(lane_id)s::int
ORDER BY stops_per_100_cycles NULLS FIRST, l.lane_id
LIMIT 99"""),
    Tool("component_usage", "Per lane and motor: how often it started, how long it ran, how many runs have no recorded stop and when it last started or stopped.", ComponentParams, f"""
WITH runs AS (
    SELECT d.lane_id, d.session_id, d.component_id, d.running, d.sim_ms, d.recorded_at, d.display_name,
           lead(d.sim_ms) OVER w AS next_ms, coalesce(d.running AND lead(d.running) OVER w, false) AS open
    FROM assistant.drives d WHERE (%(component_id)s::text IS NULL OR d.component_id = %(component_id)s::text) AND {_scope('d')}
    WINDOW w AS (PARTITION BY d.session_id, d.lane_id, d.component_id ORDER BY d.sim_ms, d.event_id)
)
SELECT r.lane_id, r.component_id, r.display_name, count(*) FILTER (WHERE r.running) AS starts,
       round(sum(coalesce(r.next_ms, s.last_sim_ms) - r.sim_ms) FILTER (WHERE r.running AND NOT r.open) / 60000.0, 1) AS minutes_running,
       count(*) FILTER (WHERE r.open) AS open_runs,
       max(r.recorded_at) FILTER (WHERE r.running) AS last_started_at, max(r.recorded_at) FILTER (WHERE NOT r.running) AS last_stopped_at
FROM runs r JOIN assistant.sessions s USING (session_id)
GROUP BY r.lane_id, r.component_id, r.display_name
ORDER BY r.lane_id, r.component_id
LIMIT 99"""),
    Tool("events", "The log in order of time, newest first: machine states, error codes, repair steps and restart tests. With stopped_only=True only the times when a machine was stopped, by the CPU or by hand.", EventParams, f"""
SELECT * FROM (
    SELECT s.session_id, s.event_id, s.lane_id, 'state' AS kind, s.to_state AS subject, s.to_name AS name, s.sim_ms, s.recorded_at
    FROM assistant.state_changes s WHERE (s.stopped OR NOT %(stopped_only)s::boolean) AND {_scope('s')}
    UNION ALL
    SELECT f.session_id, f.event_id, f.lane_id, 'fault', f.code, f.title, f.sim_ms, f.recorded_at FROM assistant.faults f WHERE NOT %(stopped_only)s::boolean AND {_scope('f')}
    UNION ALL
    SELECT m.session_id, m.event_id, m.lane_id, m.kind, coalesce(m.component_id, m.code), coalesce(m.display_name, m.result), m.sim_ms, m.recorded_at
    FROM assistant.maintenance m WHERE NOT %(stopped_only)s::boolean AND {_scope('m')}
) e
ORDER BY e.recorded_at DESC, e.event_id DESC
LIMIT %(limit)s::int"""),
    Tool("last_known_state", "The state each lane was in when the recording ended.", HistoryParams, f"""
SELECT DISTINCT ON (s.lane_id) s.lane_id, s.session_id, s.to_state AS state, s.to_name AS state_name, s.stopped, s.sim_ms, s.recorded_at
FROM assistant.state_changes s WHERE {_scope('s')}
ORDER BY s.lane_id, s.recorded_at DESC, s.event_id DESC
LIMIT 99"""),
    Tool("history_span", "From when to when there are records at all, and when the newest session began.", HistoryParams, f"""
SELECT count(*) AS sessions, min(started_at) AS first_at, max(last_seen) AS last_at, max(started_at) AS newest_began, round(sum(last_sim_ms) / 3600000.0, 2) AS simulated_hours, sum(dropped)::int AS dropped_entries
FROM assistant.sessions s
WHERE {_SESSIONS}
  AND %(lane_id)s::int IS NOT DISTINCT FROM %(lane_id)s::int
LIMIT 1"""),
)}


class Intelligence:
    """Runs a tool by name. ``observe`` sees every result, for the performance report."""

    def __init__(self, database: Database, observe: Callable[[Result], None] | None = None) -> None:
        self._database = database
        self._observe = observe

    @staticmethod
    def check(tool: str, params: dict[str, Any]) -> tuple[Tool, Params]:
        entry = TOOLS.get(tool)
        if entry is None:
            raise UnknownTool(f"There is no tool {tool!r}")
        try:
            return entry, entry.params.model_validate(params)
        except ValidationError as error:
            first = error.errors()[0]
            raise BadParameters(f"{tool}: {'.'.join(map(str, first['loc']))}: {first['msg']}") from error

    def run(self, tool: str, **params: Any) -> Result:
        entry, checked = self.check(tool, params)
        values = checked.model_dump()
        begin = time.perf_counter()
        with self._database.read() as connection, connection.cursor(row_factory=dict_row) as cursor:
            cursor.execute(entry.sql, values)
            rows = cursor.fetchmany(MAX_ROWS)
        result = Result(
            tool=tool, params={k: v for k, v in values.items() if v is not None}, rows=rows,
            truncated=len(rows) >= int(values.get("limit", MAX_ROWS)), elapsed_ms=(time.perf_counter() - begin) * 1000.0,
        )
        if self._observe is not None:
            self._observe(result)
        return result
