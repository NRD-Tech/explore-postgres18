-- Demo: Virtual generated columns (PG18 default) — compute on read, save storage
-- Run: \i /demos/03-pg18-features/02-virtual-columns.sql

\echo '=== Stored vs virtual generated columns ==='
DROP TABLE IF EXISTS products_stored CASCADE;
DROP TABLE IF EXISTS products_virtual CASCADE;

CREATE TABLE products_stored (
  id serial PRIMARY KEY,
  price decimal(10,2) NOT NULL,
  quantity int NOT NULL,
  total decimal(10,2) GENERATED ALWAYS AS (price * quantity) STORED
);

CREATE TABLE products_virtual (
  id serial PRIMARY KEY,
  price decimal(10,2) NOT NULL,
  quantity int NOT NULL,
  total decimal(10,2) GENERATED ALWAYS AS (price * quantity) VIRTUAL
);

INSERT INTO products_stored (price, quantity) SELECT 10.5, i FROM generate_series(1, 10000) i;
INSERT INTO products_virtual (price, quantity) SELECT 10.5, i FROM generate_series(1, 10000) i;

ANALYZE products_stored;
ANALYZE products_virtual;

\echo ''
\echo '=== Table sizes (virtual has no stored total column) ==='
SELECT 'products_stored' AS tbl, pg_size_pretty(pg_relation_size('products_stored')) AS size
UNION ALL
SELECT 'products_virtual', pg_size_pretty(pg_relation_size('products_virtual'));

\echo ''
\echo '=== Both return the same values ==='
SELECT id, price, quantity, total FROM products_virtual LIMIT 3;

\echo ''
\echo '=== Cleanup ==='
DROP TABLE products_stored CASCADE;
DROP TABLE products_virtual CASCADE;
