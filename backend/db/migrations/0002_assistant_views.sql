-- What the assistant may read. The read-only role bowlingsim_reader sees this schema and nothing
-- else: no base table, no write, no second statement after two seconds. The queries themselves are
-- fixed in backend/intelligence/queries.py; the model never writes SQL.

CREATE SCHEMA assistant;

CREATE VIEW assistant.sessions AS
    SELECT session_id, mode, level, started_at, last_seen, last_sim_ms, dropped FROM simulation_sessions;

CREATE VIEW assistant.lanes AS
    SELECT l.lane_id, l.name, l.pair, m.manufacturer, m.model, m.controller FROM lanes l JOIN machines m USING (lane_id);

CREATE VIEW assistant.components AS
    SELECT component_id, display_name, subsystem, parent_id, kind, status, doc_refs FROM components;

CREATE VIEW assistant.sensors AS
    SELECT s.sensor_id, s.short_name, c.display_name, s.detects, s.document_id, s.page
    FROM sensors s JOIN components c ON c.component_id = s.sensor_id;

CREATE VIEW assistant.faults AS
    SELECT f.session_id, f.event_id, f.lane_id, f.code, e.title, e.type, e.document_id, e.page, e.section, e.pdf_page,
           f.sim_ms, f.recorded_at, f.resolved_sim_ms, f.resolved_at
    FROM fault_events f JOIN error_codes e USING (code);

CREATE VIEW assistant.state_changes AS
    SELECT m.session_id, m.event_id, m.lane_id, m.from_state, m.to_state, k.display_name AS to_name, k.stopped, m.sim_ms, m.recorded_at
    FROM machine_states m JOIN state_kinds k ON k.state_id = m.to_state;

CREATE VIEW assistant.contact_changes AS
    SELECT r.session_id, r.event_id, r.lane_id, r.sensor_id, s.short_name, r.closed, r.sim_ms, r.recorded_at
    FROM sensor_readings r JOIN sensors s USING (sensor_id);

CREATE VIEW assistant.maintenance AS
    SELECT r.session_id, r.event_id, r.lane_id, r.kind, r.code, r.procedure_id, r.step_id, r.component_id, c.display_name, r.result, r.sim_ms, r.recorded_at
    FROM maintenance_records r LEFT JOIN components c USING (component_id);

CREATE VIEW assistant.cycles AS
    SELECT session_id, event_id, lane_id, kind, completed, stopped_code, duration_ms, sim_ms, recorded_at FROM machine_cycles;

CREATE VIEW assistant.drives AS
    SELECT d.session_id, d.event_id, d.lane_id, d.component_id, c.display_name, d.running, d.sim_ms, d.recorded_at
    FROM drive_changes d JOIN components c USING (component_id);

CREATE VIEW assistant.clock AS
    SELECT session_id, event_id, paused, rate, sim_ms, recorded_at FROM clock_changes;

CREATE VIEW assistant.chunks AS
    SELECT c.chunk_id, c.document_id, d.title AS document_title, d.part_number, c.revision, c.page, c.pdf_page, c.section, c.heading,
           d.applies_to, c.machine_model, c.kind, c.source_kind, c.component_ids, c.error_codes, c.tags, c.body, c.search
    FROM document_chunks c JOIN documents d USING (document_id);

CREATE VIEW assistant.embeddings AS
    SELECT chunk_id, model, embedding FROM embeddings;
