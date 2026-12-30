-- BowlingSim2027: machines, telemetry, maintenance, documents and conversations.
--
-- Two clocks are stored with every recorded fact. sim_ms is the simulation clock of the session,
-- which stops while the game is paused and runs faster when it is sped up. recorded_at is the wall
-- clock of the computer that ran the game. clock_changes says when the two parted ways, so a
-- simulated duration is never mistaken for a real one.
--
-- Everything here is what a technician could read or watch at a machine. Hidden fault data never
-- leaves Godot (docs/EVENTS.md), and no table has a column for it.

CREATE EXTENSION IF NOT EXISTS vector;

-- Documents ----------------------------------------------------------------------------------------

CREATE TABLE documents (
    document_id   text PRIMARY KEY,
    title         text NOT NULL,
    part_number   text NOT NULL,
    revision      text NOT NULL,
    -- The machines in the manual's own title, and every simulated model it may be used for.
    machine_model text NOT NULL,
    applies_to    text[] NOT NULL CHECK (cardinality(applies_to) > 0),
    sha256        text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    page_count    integer NOT NULL CHECK (page_count > 0),
    url           text,
    -- True only when the local file's bytes matched sha256 at the last ingest.
    verified      boolean NOT NULL DEFAULT false,
    ingested_at   timestamptz
);

CREATE TABLE document_chunks (
    chunk_id      text PRIMARY KEY,
    document_id   text NOT NULL REFERENCES documents ON DELETE CASCADE,
    revision      text NOT NULL,
    page          text NOT NULL,
    pdf_page      integer CHECK (pdf_page >= 1),
    section       text NOT NULL,
    heading       text NOT NULL,
    machine_model text NOT NULL,
    kind          text NOT NULL,
    source_kind   text NOT NULL,
    component_ids text[] NOT NULL DEFAULT '{}',
    error_codes   text[] NOT NULL DEFAULT '{}',
    tags          text[] NOT NULL DEFAULT '{}',
    body          text NOT NULL CHECK (body <> ''),
    search        tsvector GENERATED ALWAYS AS (
        setweight(to_tsvector('english', heading), 'A') || setweight(to_tsvector('english', body), 'B')
    ) STORED
);
CREATE INDEX document_chunks_document ON document_chunks (document_id, pdf_page);
CREATE INDEX document_chunks_search ON document_chunks USING gin (search);
CREATE INDEX document_chunks_components ON document_chunks USING gin (component_ids);
CREATE INDEX document_chunks_codes ON document_chunks USING gin (error_codes);
CREATE INDEX document_chunks_tags ON document_chunks USING gin (tags);

-- One row per chunk and embedding model, so a model can be changed without mixing vector spaces.
CREATE TABLE embeddings (
    chunk_id   text NOT NULL REFERENCES document_chunks ON DELETE CASCADE,
    model      text NOT NULL,
    embedding  vector(768) NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (chunk_id, model)
);
-- No approximate index: a few thousand vectors are compared exactly in milliseconds, while an HNSW
-- index combined with model and component filters can return fewer rows than asked for.
CREATE INDEX embeddings_model ON embeddings (model);

-- The centre ----------------------------------------------------------------------------------------

CREATE TABLE lanes (
    lane_id smallint PRIMARY KEY CHECK (lane_id BETWEEN 1 AND 99),
    name    text NOT NULL UNIQUE,
    -- Lanes 1 and 2 share a ball accelerator, and so do 3 and 4.
    pair    smallint NOT NULL
);

CREATE TABLE machines (
    machine_id   smallint PRIMARY KEY,
    lane_id      smallint NOT NULL UNIQUE REFERENCES lanes,
    manufacturer text NOT NULL,
    model        text NOT NULL,
    controller   text NOT NULL,
    document_id  text REFERENCES documents
);

CREATE TABLE components (
    component_id text PRIMARY KEY CHECK (component_id ~ '^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(\.[0-9]{2})?$'),
    display_name text NOT NULL,
    subsystem    text NOT NULL,
    parent_id    text REFERENCES components DEFERRABLE INITIALLY DEFERRED,
    kind         text NOT NULL,
    status       text NOT NULL,
    doc_refs     jsonb NOT NULL DEFAULT '[]'
);
CREATE INDEX components_subsystem ON components (subsystem);
CREATE INDEX components_parent ON components (parent_id);

CREATE TABLE sensors (
    sensor_id   text PRIMARY KEY REFERENCES components,
    short_name  text NOT NULL,
    detects     text NOT NULL,
    document_id text REFERENCES documents,
    page        text
);

CREATE TABLE state_kinds (
    state_id     text PRIMARY KEY,
    display_name text NOT NULL,
    description  text NOT NULL,
    stopped      boolean NOT NULL
);

CREATE TABLE error_codes (
    code          text PRIMARY KEY,
    standard_code text,
    extended_code text NOT NULL,
    title         text NOT NULL,
    type          text NOT NULL,
    document_id   text NOT NULL REFERENCES documents,
    page          text NOT NULL,
    section       text NOT NULL,
    pdf_page      integer
);

-- Telemetry -----------------------------------------------------------------------------------------

CREATE TABLE simulation_sessions (
    session_id  uuid PRIMARY KEY,
    mode        text NOT NULL,
    level       text NOT NULL,
    seed        bigint NOT NULL,
    started_at  timestamptz NOT NULL,
    last_seen   timestamptz NOT NULL,
    last_sim_ms bigint NOT NULL DEFAULT 0 CHECK (last_sim_ms >= 0),
    -- Entries the game or the backend had to drop because a buffer was full.
    dropped     integer NOT NULL DEFAULT 0 CHECK (dropped >= 0)
);
CREATE INDEX simulation_sessions_started ON simulation_sessions (started_at DESC);

-- (session_id, event_id) is the game's own numbering. A batch sent twice changes nothing.
CREATE TABLE sensor_readings (
    session_id  uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id    bigint NOT NULL,
    lane_id     smallint NOT NULL REFERENCES lanes,
    sensor_id   text NOT NULL REFERENCES sensors,
    closed      boolean NOT NULL,
    sim_ms      bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at timestamptz NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    -- The entry that opens a session holds the first reading of every contact.
    PRIMARY KEY (session_id, event_id, sensor_id)
);
CREATE INDEX sensor_readings_lane ON sensor_readings (lane_id, sensor_id, recorded_at DESC);
CREATE INDEX sensor_readings_time ON sensor_readings (session_id, lane_id, sim_ms);

CREATE TABLE machine_states (
    session_id  uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id    bigint NOT NULL,
    lane_id     smallint NOT NULL REFERENCES lanes,
    from_state  text NOT NULL REFERENCES state_kinds,
    to_state    text NOT NULL REFERENCES state_kinds,
    sim_ms      bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at timestamptz NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, event_id)
);
CREATE INDEX machine_states_lane ON machine_states (lane_id, recorded_at DESC);

CREATE TABLE fault_events (
    session_id      uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id        bigint NOT NULL,
    lane_id         smallint NOT NULL REFERENCES lanes,
    code            text NOT NULL REFERENCES error_codes,
    sim_ms          bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at     timestamptz NOT NULL,
    -- Set by the restart test that proved the repair, never by a reset of the controller.
    resolved_sim_ms bigint CHECK (resolved_sim_ms >= sim_ms),
    resolved_at     timestamptz,
    received_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, event_id)
);
CREATE INDEX fault_events_lane ON fault_events (lane_id, recorded_at DESC);
CREATE INDEX fault_events_code ON fault_events (code, recorded_at DESC);
CREATE INDEX fault_events_open ON fault_events (session_id, lane_id, code) WHERE resolved_at IS NULL;

CREATE TABLE maintenance_records (
    session_id   uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id     bigint NOT NULL,
    lane_id      smallint NOT NULL REFERENCES lanes,
    kind         text NOT NULL CHECK (kind IN ('step', 'restart_test')),
    code         text REFERENCES error_codes,
    procedure_id text,
    step_id      text,
    component_id text REFERENCES components,
    result       text NOT NULL,
    sim_ms       bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at  timestamptz NOT NULL,
    received_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, event_id)
);
CREATE INDEX maintenance_records_component ON maintenance_records (component_id, recorded_at DESC);
CREATE INDEX maintenance_records_lane ON maintenance_records (lane_id, recorded_at DESC);

CREATE TABLE machine_cycles (
    session_id   uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id     bigint NOT NULL,
    lane_id      smallint NOT NULL REFERENCES lanes,
    kind         text NOT NULL,
    completed    boolean NOT NULL,
    stopped_code text,
    duration_ms  integer NOT NULL CHECK (duration_ms >= 0),
    sim_ms       bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at  timestamptz NOT NULL,
    received_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, event_id)
);
CREATE INDEX machine_cycles_lane ON machine_cycles (lane_id, recorded_at DESC);

CREATE TABLE drive_changes (
    session_id   uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id     bigint NOT NULL,
    lane_id      smallint NOT NULL REFERENCES lanes,
    component_id text NOT NULL REFERENCES components,
    running      boolean NOT NULL,
    sim_ms       bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at  timestamptz NOT NULL,
    PRIMARY KEY (session_id, event_id)
);
CREATE INDEX drive_changes_lane ON drive_changes (session_id, lane_id, component_id, sim_ms);

CREATE TABLE clock_changes (
    session_id  uuid NOT NULL REFERENCES simulation_sessions ON DELETE CASCADE,
    event_id    bigint NOT NULL,
    paused      boolean NOT NULL,
    rate        real NOT NULL CHECK (rate >= 0),
    sim_ms      bigint NOT NULL CHECK (sim_ms >= 0),
    recorded_at timestamptz NOT NULL,
    PRIMARY KEY (session_id, event_id)
);

-- Conversations -------------------------------------------------------------------------------------

CREATE TABLE chat_sessions (
    chat_id    uuid PRIMARY KEY,
    session_id uuid REFERENCES simulation_sessions ON DELETE SET NULL,
    lane_id    smallint REFERENCES lanes,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE chat_messages (
    message_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    chat_id    uuid NOT NULL REFERENCES chat_sessions ON DELETE CASCADE,
    role       text NOT NULL CHECK (role IN ('user', 'assistant')),
    body       text NOT NULL,
    citations  jsonb NOT NULL DEFAULT '[]',
    actions    jsonb NOT NULL DEFAULT '[]',
    evidence   jsonb NOT NULL DEFAULT '[]',
    provider   text,
    latency_ms integer CHECK (latency_ms >= 0),
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX chat_messages_chat ON chat_messages (chat_id, message_id);
