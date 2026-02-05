-- Demo: uuidv7() — timestamp-ordered UUIDs for better B-tree locality (PG18)
-- Run: \i /demos/03-pg18-features/01-uuidv7.sql

\echo '=== uuidv4: random, poor B-tree locality ==='
\echo '=== uuidv7: time-ordered, better insert/range performance ==='

DROP TABLE IF EXISTS events_uuidv4 CASCADE;
DROP TABLE IF EXISTS events_uuidv7 CASCADE;

CREATE TABLE events_uuidv4 (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), created_at timestamptz DEFAULT now());
CREATE TABLE events_uuidv7 (id uuid PRIMARY KEY DEFAULT uuidv7(), created_at timestamptz DEFAULT now());

\echo 'Inserting 50k rows with uuidv4...'
INSERT INTO events_uuidv4 (created_at) SELECT now() - (i || ' seconds')::interval FROM generate_series(1, 50000) i;

\echo 'Inserting 50k rows with uuidv7...'
INSERT INTO events_uuidv7 (created_at) SELECT now() - (i || ' seconds')::interval FROM generate_series(1, 50000) i;

ANALYZE events_uuidv4;
ANALYZE events_uuidv7;

\echo ''
\echo '=== Index size (v4 vs v7) — v7 often more compact due to locality ==='
SELECT 'events_uuidv4' AS tbl, pg_size_pretty(pg_relation_size('events_uuidv4_pkey')) AS idx_size
UNION ALL
SELECT 'events_uuidv7', pg_size_pretty(pg_relation_size('events_uuidv7_pkey'));

\echo ''
\echo '=== uuidv7 sorts by time (no need for created_at for recency) ==='
SELECT id, created_at FROM events_uuidv7 ORDER BY id DESC LIMIT 3;

\echo ''
\echo '=== Cleanup ==='
DROP TABLE events_uuidv4 CASCADE;
DROP TABLE events_uuidv7 CASCADE;
