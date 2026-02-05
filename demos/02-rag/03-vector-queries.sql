-- Demo: Vector query patterns — similarity search, hybrid search, index tuning
-- Run after 02-rag-demo.py ingest. Run: \i /demos/02-rag/03-vector-queries.sql

\echo '=== Prerequisite: run from project root: poetry run python demos/02-rag/02-rag-demo.py ingest ==='
\echo ''

\echo '=== Pure similarity search (cosine, top 5) ==='
\echo 'Replace the placeholder vector with a real embedding from your app or 02-rag-demo.py'
SELECT id, content, 1 - (embedding <=> (SELECT embedding FROM documents LIMIT 1)) AS similarity
FROM documents
WHERE id != (SELECT id FROM documents LIMIT 1)
ORDER BY embedding <=> (SELECT embedding FROM documents LIMIT 1)
LIMIT 5;

\echo ''
\echo '=== Hybrid search: vector + SQL filters ==='
\echo 'Example: add metadata and filter by it (uncomment after adding a category column)'
-- ALTER TABLE documents ADD COLUMN IF NOT EXISTS category text;
-- UPDATE documents SET category = 'features' WHERE id IN (SELECT id FROM documents LIMIT 3);
-- SELECT id, content, 1 - (embedding <=> query_embedding) AS similarity
-- FROM documents, (SELECT embedding AS query_embedding FROM documents LIMIT 1) q
-- WHERE category = 'features'
-- ORDER BY embedding <=> query_embedding LIMIT 5;

\echo ''
\echo '=== HNSW: ef_search (query time, recall vs speed) ==='
SET hnsw.ef_search = 40;
\echo 'Higher ef_search = better recall, slower. Default often 40.'

\echo ''
\echo '=== IVFFlat: probes (query time) ==='
SET ivfflat.probes = 10;
\echo 'Higher probes = more lists scanned, better recall, slower.'

\echo ''
\echo '=== List index usage ==='
SELECT indexrelname, idx_scan FROM pg_stat_user_indexes WHERE relname = 'documents';
