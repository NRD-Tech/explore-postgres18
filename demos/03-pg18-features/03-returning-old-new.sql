-- Demo: RETURNING with OLD and NEW (PG18) — audit in one statement
-- Run: \i /demos/03-pg18-features/03-returning-old-new.sql

\echo '=== Table with price ==='
DROP TABLE IF EXISTS products CASCADE;
CREATE TABLE products (
  id serial PRIMARY KEY,
  name text NOT NULL,
  price decimal(10,2) NOT NULL
);
INSERT INTO products (name, price) VALUES ('Widget', 10.00), ('Gadget', 25.50);

\echo ''
\echo '=== UPDATE with RETURNING OLD and NEW ==='
UPDATE products
SET price = price * 1.1
WHERE name = 'Widget'
RETURNING id, name, OLD.price AS was, NEW.price AS now;

\echo ''
\echo '=== DELETE returns OLD (unchanged from before) ==='
DELETE FROM products WHERE name = 'Gadget'
RETURNING id, name, OLD.price AS deleted_price;

\echo ''
\echo '=== INSERT returns NEW only (OLD is NULL for new rows) ==='
INSERT INTO products (name, price) VALUES ('Gizmo', 15.00)
RETURNING id, name, OLD.price AS old_val, NEW.price AS new_val;

\echo ''
\echo '=== Cleanup ==='
DROP TABLE products CASCADE;
