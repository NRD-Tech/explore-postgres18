-- Demo: EXPLAIN masterclass — reading plans, anti-patterns, unused indexes
-- Run: \i /demos/01-indexing/04-explain-masterclass.sql

\echo '=== Sample table ==='
DROP TABLE IF EXISTS explain_demo CASCADE;
CREATE TABLE explain_demo (
  id serial PRIMARY KEY,
  code integer NOT NULL,
  label text NOT NULL
);
CREATE INDEX idx_explain_demo_code ON explain_demo (code);
INSERT INTO explain_demo (code, label)
SELECT i % 100, 'label-' || i FROM generate_series(1, 100000) i;
ANALYZE explain_demo;

\echo ''
\echo '=== Good: index used for equality on code ==='
EXPLAIN (ANALYZE, BUFFERS, FORMAT TEXT)
SELECT * FROM explain_demo WHERE code = 42;

\echo ''
\echo '=== Anti-pattern: function on indexed column prevents index use ==='
EXPLAIN (ANALYZE, BUFFERS, FORMAT TEXT)
SELECT * FROM explain_demo WHERE code + 0 = 42;

\echo ''
\echo '=== Anti-pattern: implicit cast (e.g. comparing int to text) ==='
\echo '(If we had an index on a text column, WHERE text_col = 123 would not use it)'
\echo 'Here we show cost/rows: notice actual vs estimated rows'
EXPLAIN (ANALYZE, FORMAT TEXT)
SELECT * FROM explain_demo WHERE code = 42;

\echo ''
\echo '=== pg_stat_user_indexes: idx_scan shows usage ==='
SELECT schemaname, relname, indexrelname, idx_scan, idx_tup_read, idx_tup_fetch
FROM pg_stat_user_indexes
WHERE relname = 'explain_demo';

\echo ''
\echo '=== Cleanup ==='
DROP TABLE explain_demo CASCADE;
