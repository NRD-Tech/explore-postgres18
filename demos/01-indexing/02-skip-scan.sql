-- Demo: PG18 B-tree skip scan — use composite index without leading column
-- Run: \i /demos/01-indexing/02-skip-scan.sql

\echo '=== Creating sales table with composite index (region, category, sale_date) ==='
DROP TABLE IF EXISTS sales CASCADE;
CREATE TABLE sales (
  id serial PRIMARY KEY,
  region varchar(20) NOT NULL,
  category varchar(30) NOT NULL,
  product_name varchar(100) NOT NULL,
  sale_date date NOT NULL,
  amount decimal(10,2) NOT NULL,
  sales_rep varchar(50) NOT NULL
);

CREATE INDEX idx_sales_analytics ON sales (region, category, sale_date);

INSERT INTO sales (region, category, product_name, sale_date, amount, sales_rep)
SELECT
  (array['north','south','east','west'])[1 + (i % 4)],
  (array['electronics','clothing','food','books'])[1 + (i % 4)],
  'Product ' || i,
  '2023-01-01'::date + (i % 365),
  (random() * 1000)::decimal(10,2),
  'rep-' || (i % 20)
FROM generate_series(1, 100000) i;

ANALYZE sales;

\echo ''
\echo '=== Query filtering only on category and sale_date (no region) ==='
\echo '=== PG18 can use skip scan on (region, category, sale_date) ==='
EXPLAIN (ANALYZE, BUFFERS, FORMAT TEXT)
SELECT region, category, sum(amount)
FROM sales
WHERE category = 'electronics' AND sale_date BETWEEN '2023-06-01' AND '2023-06-30'
GROUP BY region, category;

\echo ''
\echo '=== Same with EXPLAIN (COSTS OFF) to see plan structure ==='
EXPLAIN (COSTS OFF, FORMAT TEXT)
SELECT region, category, sum(amount)
FROM sales
WHERE category = 'electronics' AND sale_date BETWEEN '2023-06-01' AND '2023-06-30'
GROUP BY region, category;

\echo ''
\echo '=== Cleanup ==='
DROP TABLE sales CASCADE;
