# Part 1: Indexing and Performance

**Narrative:** You know B-tree. But do you know *when not* to use it?

**Running demos:** All SQL demos can be run via Docker Compose (commands shown below). Alternatively, connect to psql with `./scripts/run-demo.sh` and use `\i /demos/.../filename.sql` to run demos interactively.

---

## Quick primer: Big-O notation

Big-O describes how the time to do something **grows** as the data gets bigger. It's not about exact milliseconds — it's about the *shape* of the growth curve.

| Notation | Plain English | Example |
|----------|--------------|---------|
| **O(1)** | Constant — same speed no matter the size | Hash lookup: 10 rows or 10 billion, one hop |
| **O(log N)** | Logarithmic — barely grows | B-tree lookup: 1 million rows? ~20 comparisons. 1 billion? ~30. |
| **O(N)** | Linear — doubles when data doubles | Sequential scan: must check every row |
| **O(N log N)** | Slightly worse than linear | Sorting all rows |

A concrete way to feel it:

```
  Rows (N)         O(1)    O(log N)    O(N)           O(N log N)
  ──────────────   ─────   ────────    ──────────     ───────────
  1,000            1       10          1,000          10,000
  1,000,000        1       20          1,000,000      20,000,000
  1,000,000,000    1       30          1,000,000,000  30,000,000,000
```

**The takeaway:** Indexes turn O(N) scans into O(log N) or O(1) lookups. That's why a query on 1 billion rows can still return in milliseconds — if the right index exists.

---

## Why index choice matters

Every index type organizes data differently. The wrong choice means Postgres ignores your index entirely — or stores one that's 500x larger than it needs to be. Today we'll build intuition for **how** each index works internally, so the "when to use it" becomes obvious.

---

## The heap: where your actual data lives

In Postgres, when you create a table, the rows are stored in a structure called the **heap**. It's just an unordered pile of data pages on disk — rows get appended wherever there's free space.

```
  The Heap (your table on disk):
  ┌────────────┐  ┌────────────┐  ┌────────────┐  ┌────────────┐
  │  Page 0    │  │  Page 1    │  │  Page 2    │  │  Page 3    │  ...
  │ row, row,  │  │ row, row,  │  │ row, row,  │  │ row, row,  │
  │ row, row   │  │ row, row   │  │ row        │  │ row, row   │
  └────────────┘  └────────────┘  └────────────┘  └────────────┘
  No particular order — just wherever they fit.
```

Without an index, finding a row means scanning the entire heap page by page — that's a **sequential scan**. An index is a separate, organized structure that says "the row you want is on page 2, slot 3" so Postgres can jump straight there instead of reading everything.

Every index type you'll see below works the same way at a high level: it maps **search keys -> locations in the heap**. The difference is *how* they organize those keys.

---

## Primary Keys — Automatic B-tree Indexes

When you declare a column as `PRIMARY KEY`, Postgres **automatically creates a unique B-tree index** on that column (or columns, for composite primary keys). You don't get a choice of index type — it's always B-tree.

```sql
CREATE TABLE users (
    id SERIAL PRIMARY KEY,   -- Postgres automatically creates a unique B-tree index
    email TEXT NOT NULL
);

-- This is equivalent to:
CREATE TABLE users (
    id SERIAL NOT NULL,
    email TEXT NOT NULL,
    CONSTRAINT users_pkey PRIMARY KEY (id)
);
-- Behind the scenes, PRIMARY KEY (id) creates:
--   CREATE UNIQUE INDEX users_pkey ON users USING btree (id);
```

**Why B-tree?** A primary key must enforce two things: **uniqueness** and **NOT NULL**. B-tree is the only index type that natively supports unique constraint enforcement in Postgres. Hash indexes, BRIN, and GIN cannot enforce uniqueness — they don't maintain the sorted structure needed to efficiently detect duplicates during inserts.

**Common misconception:** "Primary keys use hash indexes because lookups are O(1)." In reality, B-tree lookups are O(log N), but for practical table sizes the difference is negligible — a B-tree on 1 billion rows needs only ~30 comparisons. And B-tree gives you range scans and ordering for free, which hash cannot.

```
  What happens when you INSERT with a primary key:

  1. Compute where the new key belongs in the B-tree
  2. Check the leaf page — is this key already there?
     ├── Yes → ERROR: duplicate key violates unique constraint
     └── No  → Insert the key into the B-tree + append the row to the heap
```

**You can verify this yourself:**
```sql
-- See the index Postgres created for your primary key:
SELECT indexname, indexdef
FROM pg_indexes
WHERE tablename = 'your_table';

-- Output:
--  indexname     |                indexdef
-- --------------+-----------------------------------------------
--  your_table_pkey | CREATE UNIQUE INDEX your_table_pkey ON your_table USING btree (id)
```

**Key takeaway:** Every primary key is a B-tree index. If you understand B-tree (below), you understand how your primary key lookups work.

---

## B-tree — The Swiss Army Knife

**Demo file:** `demos/01-indexing/01-index-types.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/01-indexing/01-index-types.sql
```

### Think of it like a library

Imagine a library with 1 million books. Without any organization, finding a book means walking every shelf — that's a sequential scan. A B-tree is like the library's catalog system:

```
  "I want a book by 'Miller'"

  Floor directory (root):        "A-F → Floor 1,  G-M → Floor 2,  N-Z → Floor 3"
                                                    │
                                          go to Floor 2
                                                    │
                                                    v
  Shelf signs (internal nodes):  "G-I → Shelf 4,  J-L → Shelf 5,  M → Shelf 6"
                                                                     │
                                                           go to Shelf 6
                                                                     │
                                                                     v
  Books on shelf (leaf):         [...Martin, Mason, Meyer, Miller, Moore...]
                                                                ^
                                                          found it!
```

You didn't search the whole library. You made 3 decisions and went straight to the right shelf. That's a B-tree: a sorted, balanced tree of signposts that narrows the search at each level.

### How it actually looks inside Postgres

Each "signpost" and "shelf" is an 8KB page on disk:

```
                    ┌──────────────────────┐
                    │   [50]  [100]  [150] │   <- Root page: "which child?"
                    └──┬───────┬───────┬───┘
              ┌────────┘       │       └────────┐
              v                v                v
       ┌────────────┐  ┌────────────┐  ┌─────────────┐
       │ 10 20 30 40│  │ 60 70 80 90│  │ 110 120 130 │  <- Leaf pages
       └──────┬─────┘  └──────┬─────┘  └──────┬──────┘   (sorted, linked)
              │                │                │
              v                v                v
          heap rows        heap rows        heap rows
```

### Walking through a lookup

`WHERE user_id = 70`:

1. **Read root page** — 70 is between 50 and 100, so follow the middle pointer.
2. **Read leaf page** — Binary-search within the page: ..., 60, 70, 80, ... found it.
3. **Follow the pointer to the heap** — Fetch the actual row.

That's 3 page reads — regardless of whether the table has 1,000 rows or 100 million. This is O(log N): doubling the table size adds roughly *one* more page read.

### Walking through a range scan

`WHERE price BETWEEN 50 AND 90`:

1. **Find the starting point** — Same tree walk as above to find 50.
2. **Scan right along the leaf pages** — Leaf pages are linked together in sorted order, so Postgres just reads 50, 60, 70, 80, 90 by following the chain.

This is why B-trees are great for range queries and `ORDER BY` — the data is already sorted in the leaves.

### Best for

- Equality: `WHERE x = 42`
- Range: `WHERE x BETWEEN 10 AND 50`
- Sorting: `ORDER BY x` (already sorted in the leaves!)
- Prefix matching: `WHERE name LIKE 'Foo%'`

### Worst for

"Does this JSONB contain key X?" or "Does this array overlap with [a, b]?" — B-tree can only compare *whole* values, not look *inside* them.

---

## BRIN — Block Range Index (the tiny one)

**Demo file:** `demos/01-indexing/01-index-types.sql` (same demo as above)

BRIN does not index individual rows. Instead, it stores the **min and max value per block range** (default 128 pages). Think of it as a table of contents rather than a full index.

```
  Table blocks (pages on disk):
  ┌──────────┬──────────┬──────────┬──────────┬──────────┐
  │ Block 0  │ Block 1  │ Block 2  │ Block 3  │ Block 4  │  ...
  │ Jan-Mar  │ Apr-Jun  │ Jul-Sep  │ Oct-Dec  │ Jan-Mar  │
  └──────────┴──────────┴──────────┴──────────┴──────────┘

  BRIN index (very small!):
  ┌──────────────────────────────────────────────────┐
  │ Blocks 0-127:   min=Jan 1   max=Mar 28           │
  │ Blocks 128-255: min=Mar 28  max=Jun 22           │
  │ Blocks 256-383: min=Jun 22  max=Sep 15           │
  │ ...                                               │
  └──────────────────────────────────────────────────┘
```

**How a lookup works:** To find `WHERE occurred_at BETWEEN 'Jun 1' AND 'Jun 30'`, Postgres scans the tiny BRIN summary and immediately rules out block ranges whose max < Jun 1 or min > Jun 30. It only reads the surviving block ranges from the heap.

**Key insight — size comparison from our demo:**
| Index | Size |
|-------|------|
| B-tree on `occurred_at` | **11 MB** |
| BRIN on `occurred_at` | **24 KB** |

That's a **~460x** difference. BRIN is almost free in terms of storage and write overhead.

**Best for:** Columns where physical row order on disk correlates with value order. Append-only tables with timestamps are the classic example.

**Worst for:** Randomly ordered data — if Jan and Dec values are scattered across the same blocks, every block range matches and BRIN can't skip anything.

---

## GIN — Generalized Inverted Index (the "contains" index)

**Demo file:** `demos/01-indexing/01-index-types.sql` (same demo as above)

GIN works like the index at the back of a textbook. Instead of "row -> values", it flips the relationship to "value -> list of rows that contain it."

```
  Normal table:                        GIN inverted index:
  ┌────┬─────────────────────┐         ┌───────────┬──────────────────┐
  │ id │ tags                │         │ key       │ posting list     │
  ├────┼─────────────────────┤         ├───────────┼──────────────────┤
  │  1 │ {postgres, sql}     │         │ "golang"  │ [3]              │
  │  2 │ {postgres, docker}  │   =>    │ "docker"  │ [2, 4]           │
  │  3 │ {golang, docker}    │         │ "postgres"│ [1, 2, 4]        │
  │  4 │ {postgres, docker}  │         │ "sql"     │ [1]              │
  └────┴─────────────────────┘         └───────────┴──────────────────┘
```

**How a lookup works:** To find `WHERE tags @> '{postgres}'`, Postgres looks up "postgres" in the GIN tree and gets the posting list `[1, 2, 4]` — done. No table scan needed.

**Best for:**
- JSONB containment: `payload @> '{"key": "val"}'`
- Array overlap/containment: `tags @> ARRAY['a']`
- Full-text search: `tsvector @@ tsquery`

**Trade-off:** GIN indexes are slower to build and update because every INSERT may add entries to many posting lists. Postgres batches pending entries in a "fast update" list to amortize the cost.

---

## Hash — Equality Only, Nothing Else

**Demo file:** `demos/01-indexing/01-index-types.sql`

A hash index computes `hash(value)` and stores it in a bucket. The lookup is direct: hash the search value, go to that bucket, find matching rows.

```
  hash("purchase") = 0xA3  ──►  Bucket 0xA3: [row 4, row 8, row 12, ...]
  hash("click")    = 0x7F  ──►  Bucket 0x7F: [row 1, row 5, row 9, ...]
  hash("signup")   = 0x12  ──►  Bucket 0x12: [row 3, row 7, row 11, ...]
```

**Best for:** Pure equality (`WHERE event_type = 'purchase'`) when you'll *never* need range scans or sorting on this column.

**Why not use it more?** B-tree handles equality *and* ranges *and* sorting. Hash only does equality. In practice, hash indexes are niche — useful when you have a very high-cardinality column and want a slightly smaller/faster equality index than B-tree.

---

## Choosing the Right Index — Decision Flowchart

```
             ┌───────────────────────────────┐
             │ What does your WHERE clause do?│
             └───────────┬───────────────────┘
                         │
          ┌──────────────┼──────────────────────┐
          v              v                      v
   Equality only?   Range / Sort?     "Contains" / FTS?
          │              │                      │
          v              v                      v
   ┌──────────┐   ┌─────────────┐       ┌──────────┐
   │   Hash   │   │ Data in     │       │   GIN    │
   │ (or just │   │ disk order? │       │          │
   │  B-tree) │   ├──────┬──────┤       └──────────┘
   └──────────┘   │ Yes  │  No  │
                  v      v      
            ┌───────┐ ┌───────┐ 
            │ BRIN  │ │ B-tree│ 
            └───────┘ └───────┘ 
```

---

## PG18: B-tree Skip Scan (Demo 1b)

**Demo file:** `demos/01-indexing/02-skip-scan.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/01-indexing/02-skip-scan.sql
```

### The problem: leading-column requirement

Before PG18, a composite B-tree index `(region, category, sale_date)` was sorted like a phone book: first by region, then by category within each region, then by date. If your query only filters on `category` — the *second* column — Postgres couldn't use the index efficiently. You'd need a separate index on `(category, sale_date)`.

```
  Composite index (region, category, sale_date):

  east, books,     2023-01-05       The index is sorted by region first.
  east, clothing,  2023-01-12       If you ask for category='electronics',
  east, electronics, 2023-01-01     the matching entries are scattered
  east, electronics, 2023-02-15     across all four region sections.
  north, books,    2023-01-03       
  north, electronics, 2023-01-08   <- There's no single range to scan.
  south, books,    2023-01-07
  south, electronics, 2023-01-02
  west,  electronics, 2023-01-10
```

### The PG18 solution: skip scan

Skip scan walks the index and "jumps" over each distinct value of the leading column. Since there are only 4 regions, it effectively does 4 small range scans instead of one full table scan:

```
  Skip Scan on (region, category, sale_date):

  Step 1: Seek to (east, electronics, *)     ──► scan matching rows
  Step 2: Skip to (north, electronics, *)    ──► scan matching rows
  Step 3: Skip to (south, electronics, *)    ──► scan matching rows
  Step 4: Skip to (west, electronics, *)     ──► scan matching rows
           Done! (4 seeks instead of a full scan)
```

**When it shines:** The leading column has *low cardinality* (few distinct values). With 4 regions, that's 4 seeks. With 1 million distinct leading values, skip scan is no better than a seq scan — use a different index instead.

**Why it matters:** One composite index now serves more query shapes. Fewer indexes = less storage, less write amplification, less maintenance.

---

## Advanced Index Patterns (Demo 1c)

**Demo file:** `demos/01-indexing/03-advanced-indexes.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/01-indexing/03-advanced-indexes.sql
```

### 1. Partial Index — index only the rows you query

A normal index on `user_id` indexes all 100K rows. But if 90% of your queries add `WHERE deleted_at IS NULL`, you're indexing 10K soft-deleted rows for nothing.

```sql
CREATE INDEX idx_orders_active ON orders (user_id) WHERE deleted_at IS NULL;
```

```
  Full index:                     Partial index:
  ┌──────────────────────┐        ┌──────────────────────┐
  │ All 100K rows        │        │ Only 90K active rows │
  │ (including deleted)  │        │ (deleted excluded)   │
  │ Size: ~2 MB          │        │ Size: ~1.8 MB        │
  └──────────────────────┘        └──────────────────────┘

  Bonus: Postgres knows the index only contains
  active rows, so queries with WHERE deleted_at IS NULL
  use it directly — faster and smaller.
```

**Use when:** Your queries almost always include the same filter condition (soft-delete, status, tenant_id).

### 2. Expression Index — index computed values

Postgres can only use an index if the query matches the indexed expression *exactly*. If you index `email` but query `WHERE lower(email) = '...'`, the index is useless — `lower(email)` is a different expression.

```sql
CREATE INDEX idx_users_email_lower ON users (lower(email));
```

```
  Table rows:                     Expression index:
  ┌──────────────────────────┐    ┌──────────────────────────┐
  │ user1@Example.COM        │    │ user1@example.com -> row1│
  │ User2@EXAMPLE.com        │ => │ user2@example.com -> row2│
  │ USER3@example.com        │    │ user3@example.com -> row3│
  └──────────────────────────┘    └──────────────────────────┘

  Now WHERE lower(email) = 'user2@example.com'
  hits the index directly.
```

### 3. Covering Index (INCLUDE) — avoid heap lookups

A normal index scan finds matching row pointers, then goes to the heap (table) to fetch the full row. An **index-only scan** skips the heap entirely — but only if *all* columns the query needs are in the index.

`INCLUDE` lets you attach extra columns to the index without affecting sort order:

```sql
CREATE INDEX idx_logs_level_include ON logs (level) INCLUDE (message, created_at);
```

```
  Regular index scan (2 steps):          Index-only scan (1 step):
  ┌─────────┐    ┌──────────────┐        ┌──────────────────────────────────┐
  │  Index  │───>│  Heap (table)│        │  Index (has level + message +    │
  │ (level) │    │  (all cols)  │        │          created_at)             │
  └─────────┘    └──────────────┘        └──────────────────────────────────┘
  Find key,       then fetch row          Find key AND get all needed
  follow pointer  for message,            columns in one read. No heap
                  created_at              access needed.
```

**Use when:** A frequently-run query only needs a few columns beyond the indexed key. The trade-off is a slightly larger index.

---

## EXPLAIN Masterclass (Demo 1d)

**Demo file:** `demos/01-indexing/04-explain-masterclass.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/01-indexing/04-explain-masterclass.sql
```

### Reading EXPLAIN output

```
Bitmap Heap Scan on explain_demo  (cost=16.25..691.77 rows=1027 width=19)
                                         ^              ^         ^
                                   startup cost    est. rows   row width
  (actual time=0.124..0.560 rows=1000.00 loops=1)
                                    ^
                              actual rows returned
```

**Key things to look for:**

- **Estimated vs actual rows:** If estimated says 1027 but actual is 50000, your statistics are stale. Run `ANALYZE`.

- **Buffers — understanding the cache:**

  Postgres doesn't read from disk every time. It keeps a cache of recently-used pages in memory called **shared buffers**. The `Buffers:` line in EXPLAIN tells you where pages came from:

  ```
  Buffers: shared hit=639            <- 639 pages found in cache (fast, no disk I/O)
  Buffers: shared hit=10 read=200    <- 10 from cache, 200 had to be fetched from disk (slow)
  Buffers: shared read=500           <- all 500 came from disk (cold cache, first run)
  ```

  Think of it like a web browser cache: `hit` means "already had it in memory" (microseconds), `read` means "had to go to disk for it" (milliseconds). A query that shows all `hit` and zero `read` is running entirely from RAM — as fast as it can get.

  **Why it matters:** If a query that should be fast shows a lot of `read`, either the cache is cold (just run it again) or your `shared_buffers` setting is too small for your working set.

- **Seq Scan on a large table:** Either no usable index exists, or the planner thinks a seq scan is cheaper (often correct when returning >5-10% of rows).

### Anti-pattern: expressions on indexed columns

```sql
-- Index on "code" exists, but this query CANNOT use it:
WHERE code + 0 = 42     -- expression wraps the column
WHERE CAST(code AS text) = '42'  -- implicit cast changes the type

-- This DOES use the index:
WHERE code = 42          -- bare column = value
```

The rule: the indexed expression must appear *unchanged* on one side of the operator.

### Finding unused indexes

```sql
SELECT indexrelname, idx_scan, pg_size_pretty(pg_relation_size(indexrelid))
FROM pg_stat_user_indexes
ORDER BY idx_scan ASC;
```

If `idx_scan = 0` for weeks on a production system, that index is dead weight — consuming disk, slowing writes, and doing nothing for reads.

---

## Summary

| Index | How it works | Best for | Watch out |
|-------|-------------|----------|-----------|
| **B-tree** | Sorted balanced tree | Equality, ranges, sorting, **primary keys** | Default choice; overkill for pure equality |
| **BRIN** | Min/max per block range | Time-series, append-only | Useless if data isn't physically ordered |
| **GIN** | Inverted index (value -> rows) | JSONB, arrays, full-text | Slower writes; larger on disk |
| **Hash** | Hash buckets | Pure equality only | Can't range scan or sort |

**Advanced patterns:** Partial (smaller), expression (computed), covering/INCLUDE (index-only scans).

**PG18 skip scan:** One composite B-tree now serves queries that skip the leading column, as long as that column has low cardinality.

**Always verify with:** `EXPLAIN (ANALYZE, BUFFERS)` and `pg_stat_user_indexes`.
