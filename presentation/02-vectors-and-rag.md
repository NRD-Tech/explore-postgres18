# Part 2: Vectors and RAG in PostgreSQL

**Narrative:** Your database already knows how to do semantic search.

**Running demos:** SQL demos use Docker Compose (commands below). The RAG Python demo runs via Docker too so it connects to Postgres on the same network — no port or password issues. Put `OPENAI_API_KEY` in `.env` in the project root.

---

## Why pgvector?

- Store embeddings in the same database as your relational data.
- One backup, one connection pool, one set of tools.
- Combine vector similarity with normal SQL (filters, joins, security).

---

## Setup (Demo 2a)

**File:** `demos/02-rag/01-pgvector-setup.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/02-rag/01-pgvector-setup.sql
```

- `CREATE EXTENSION vector;`
- Table with `embedding vector(1536)` for OpenAI `text-embedding-3-small`.
- **Distance operators:** `<->` L2, `<=>` cosine, `<#>` inner product.
- **Indexes:** HNSW (good for incremental, often better recall) and IVFFlat (fast build, tune with `lists`/`probes`).

Run this first so the `documents` table and indexes exist.

---

## End-to-end RAG (Demo 2b)

**File:** `demos/02-rag/02-rag-demo.py`

**Run demo (recommended — uses Docker, connects to Postgres on same network):**
```bash
# Ingest sample documents (builds the rag image first time)
docker compose run --rm rag ingest

# Query with a question
docker compose run --rm rag query "What is new in PostgreSQL 18?"
```

1. **Ingest:** `ingest` — embeds sample paragraphs (PostgreSQL 18 / pgvector facts), stores them in `documents`.
2. **Query:** `query "Your question?"` — embeds the question, finds top-3 similar chunks, sends them + question to GPT, prints answer.

Uses `OPENAI_API_KEY` from `.env` in the project root.

---

## Vector query patterns (Demo 2c)

**File:** `demos/02-rag/03-vector-queries.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/02-rag/03-vector-queries.sql
```

### Pure similarity search

Find the k most semantically similar rows. The `<=>` operator returns **cosine distance** (0 = identical, 1 = completely different). Sort by it ascending, take the top k:

```sql
SELECT id, content, 1 - (embedding <=> query_embedding) AS similarity
FROM documents
ORDER BY embedding <=> query_embedding
LIMIT 5;
```

### Hybrid search — the killer feature over standalone vector DBs

Combine similarity with normal SQL filters in one query. Pinecone/Weaviate/Qdrant can't do this natively — you'd need a separate metadata filter API. In pgvector it's just a `WHERE` clause:

```sql
SELECT id, content, 1 - (embedding <=> query_embedding) AS similarity
FROM documents
WHERE category = 'features' AND created_at > '2024-01-01'
ORDER BY embedding <=> query_embedding
LIMIT 5;
```

### Real-world examples

Below are queries you'd write in a production app. Each one shows how pgvector + SQL replaces what would normally be a separate vector database *and* a separate API call.

**1. Support ticket deflection** -- "Has anyone asked this before?"

A user submits a support ticket. Before creating it, search past resolved tickets for something similar:

```sql
-- embed the new ticket text in your app, pass it as $1
SELECT id, title, resolution,
       1 - (embedding <=> $1) AS similarity
FROM support_tickets
WHERE status = 'resolved'
  AND created_at > now() - interval '6 months'
ORDER BY embedding <=> $1
LIMIT 5;
```

This combines vector similarity (find tickets about the same *topic*) with SQL filters (only resolved, only recent). A standalone vector DB would need you to encode those filters as metadata and hope its filter API supports date ranges.

**2. Product recommendations** -- "Show me similar products in stock"

```sql
-- $1 = embedding of the product the user is currently viewing
SELECT p.id, p.name, p.price, p.image_url,
       1 - (p.embedding <=> $1) AS similarity
FROM products p
WHERE p.in_stock = true
  AND p.category = 'electronics'
  AND p.id != 42  -- exclude the current product
ORDER BY p.embedding <=> $1
LIMIT 8;
```

The embedding captures *what the product looks like / does* (computed from its description or image). The WHERE clause handles business logic that has nothing to do with similarity.

**3. RAG with access control** -- "Search docs, but only ones this user can see"

```sql
-- $1 = embedding of the user's question
-- $2 = the user's team_id
SELECT d.id, d.title, d.chunk_text,
       1 - (d.embedding <=> $1) AS similarity
FROM document_chunks d
JOIN document_permissions dp ON dp.document_id = d.document_id
WHERE dp.team_id = $2
ORDER BY d.embedding <=> $1
LIMIT 3;
```

With a standalone vector DB you'd have to fetch candidate IDs first, then filter by permissions in your app, then go back for content. In Postgres it's one query with a JOIN.

---

### Tuning recall vs speed

Vector indexes are **approximate** — they trade a small amount of accuracy (recall) for much faster searches. Two knobs control this trade-off:

| Index type | Tuning parameter | What it does | Default |
|-----------|-----------------|-------------|---------|
| **HNSW** | `SET hnsw.ef_search = 40` | How many candidates to explore at query time. Higher = better recall, slower. | 40 |
| **IVFFlat** | `SET ivfflat.probes = 1` | How many of the index's partitions to search. Higher = better recall, slower. | 1 |

Start with defaults. If your results feel "off" (relevant docs not showing up), increase the value. If queries are too slow, decrease it.

---

## Pros and cons of RAG in the database

| Pros | Cons |
|------|------|
| No extra infra | Not built for billions of vectors |
| ACID, backups, replication | pgvector is an extension, not core |
| Hybrid: vector + SQL filters | Fewer tuning knobs than dedicated vector DBs |
| One stack, one security model | |

**Sweet spot:** Roughly 1–50M vectors, sub-second latency, when you want vectors and relational data together.

---

## Summary

- pgvector gives you vector storage and similarity search inside Postgres.
- Run `01-pgvector-setup.sql`, then the Python RAG script (ingest then query).
- Use hybrid queries (vector + WHERE) and tune HNSW/IVFFlat for your workload.
