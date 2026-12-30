-- What searching the manuals needs besides the passages themselves.

-- Which reader, part names and hand-checked copies the stored passages were made with. A document is
-- read again when any of them changed.
ALTER TABLE documents ADD COLUMN build text;

CREATE TABLE embedding_models (
    model     text PRIMARY KEY,
    passages  integer NOT NULL CHECK (passages >= 0),
    -- The words and the projection of a model that was fitted to these passages here. Null for a model
    -- that a provider runs.
    fitted    bytea,
    fitted_at timestamptz NOT NULL DEFAULT now()
);

-- In how many passages each word stem occurs. PostgreSQL's own ranking treats "pin", which is on every
-- page, like "photosensor". Refreshed at the end of every ingest.
CREATE MATERIALIZED VIEW search_terms AS
    SELECT word AS lexeme, ndoc AS passages FROM ts_stat('SELECT search FROM public.document_chunks');
CREATE UNIQUE INDEX search_terms_lexeme ON search_terms (lexeme);

CREATE VIEW assistant.search_terms AS SELECT lexeme, passages FROM search_terms;

CREATE VIEW assistant.embedding_models AS SELECT model, passages, fitted, fitted_at FROM embedding_models;

CREATE VIEW assistant.documents AS
    SELECT document_id, title, part_number, revision, machine_model, applies_to, page_count, url, verified, ingested_at FROM documents;
