# Part 3: Notable PG18 Features

**Narrative:** Four features that will change how you write SQL.

**Running demos:** All SQL demos can be run via Docker Compose (commands shown below). Alternatively, connect to psql with `./scripts/run-demo.sh` and use `\i /demos/.../filename.sql` to run demos interactively.

---

## uuidv7() (Demo 3a)

**File:** `demos/03-pg18-features/01-uuidv7.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/03-pg18-features/01-uuidv7.sql
```

- **uuidv4:** Random; B-tree indexes get random insert patterns and more fragmentation.
- **uuidv7:** Time-ordered; same as “version 7” UUIDs — sort by id ≈ sort by creation time.

Use `DEFAULT uuidv7()` on primary key columns when you want globally unique, time-ordered IDs without a separate `created_at` for recency. Better cache locality and range scans.

---

## Virtual generated columns (Demo 3b)

**File:** `demos/03-pg18-features/02-virtual-columns.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/03-pg18-features/02-virtual-columns.sql
```

- **STORED:** Value written to disk; faster reads, uses space, slower writes.
- **VIRTUAL (PG18 default):** Computed on read; no extra storage, faster writes.

### Creating virtual vs stored columns

```sql
CREATE TABLE line_items (
  id serial PRIMARY KEY,
  price decimal(10,2) NOT NULL,
  quantity int NOT NULL,
  -- PG18: VIRTUAL is now the default, so this is optional
  total decimal(10,2) GENERATED ALWAYS AS (price * quantity) VIRTUAL,
  -- if you need to index it, use STORED instead
  total_stored decimal(10,2) GENERATED ALWAYS AS (price * quantity) STORED
);
```

### Real-world examples

**Display name from first + last (cheap expression, no reason to store it):**

```sql
CREATE TABLE employees (
  id serial PRIMARY KEY,
  first_name text NOT NULL,
  last_name text NOT NULL,
  display_name text GENERATED ALWAYS AS (first_name || ' ' || last_name) VIRTUAL
);

SELECT display_name FROM employees;
-- "Alice Smith" — computed on the fly, never stored on disk
```

**BMI from height and weight:**

```sql
CREATE TABLE patients (
  id serial PRIMARY KEY,
  weight_kg decimal(5,1) NOT NULL,
  height_m decimal(3,2) NOT NULL,
  bmi decimal(4,1) GENERATED ALWAYS AS (weight_kg / (height_m * height_m)) VIRTUAL
);
```

**When to use STORED instead:** If you need to `CREATE INDEX` on the column, put a `NOT NULL` constraint on it, or the expression is expensive to compute. Virtual columns cannot be indexed in PG18.

Use virtual when the expression is cheap and you care about storage and write cost. Use stored when you need to index the column or the expression is expensive.

---

## RETURNING OLD and NEW (Demo 3c)

**File:** `demos/03-pg18-features/03-returning-old-new.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/03-pg18-features/03-returning-old-new.sql
```

In PG18 you can use **OLD** and **NEW** in RETURNING to get both the previous and updated values in one statement — no extra SELECT needed.

### Price change audit log in one statement

Before PG18 you'd need a trigger or a separate SELECT before the UPDATE. Now:

```sql
-- Apply a 10% price increase and log what changed
WITH changes AS (
  UPDATE products
  SET price = price * 1.10
  WHERE category = 'electronics'
  RETURNING id, name, OLD.price AS old_price, NEW.price AS new_price
)
INSERT INTO price_audit_log (product_id, product_name, old_price, new_price, changed_at)
SELECT id, name, old_price, new_price, now() FROM changes;
```

One round trip: update the prices, capture the before/after, and write the audit log.

### Inventory adjustment with diff

```sql
UPDATE inventory
SET quantity = quantity - 5
WHERE product_id = 101
RETURNING product_id,
          OLD.quantity AS was_in_stock,
          NEW.quantity AS now_in_stock;

--  product_id | was_in_stock | now_in_stock
-- ------------+--------------+--------------
--         101 |           23 |           18
```

### DELETE — OLD gives you what was removed

```sql
DELETE FROM sessions
WHERE expires_at < now()
RETURNING OLD.user_id, OLD.expires_at;
-- returns every expired session that was just deleted
```

### INSERT — NEW gives you generated/default values

```sql
INSERT INTO orders (customer_id, total)
VALUES (42, 99.99)
RETURNING NEW.id, NEW.created_at;
-- returns the auto-generated id and default timestamp
```

---

## Temporal constraints (Demo 3d)

**File:** `demos/03-pg18-features/04-temporal-constraints.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/03-pg18-features/04-temporal-constraints.sql
```

- **PRIMARY KEY (id, valid_range WITHOUT OVERLAPS):** Same `id` cannot have two rows whose `valid_range` overlaps.
- **Temporal foreign key:** Reference the temporal PK with `PERIOD`; the referenced row’s period must contain the referencing row’s period.

### Example: Employee role history

An employee can have different roles over time, but never two roles at once:

```sql
CREATE TABLE employee_roles (
  employee_id int NOT NULL,
  valid_during tstzrange NOT NULL,
  role text NOT NULL,
  PRIMARY KEY (employee_id, valid_during WITHOUT OVERLAPS)
);

-- Alice was an Engineer in 2023, then promoted to Senior Engineer in 2024
INSERT INTO employee_roles VALUES (1, '[2023-01-01, 2024-01-01)', 'Engineer');
INSERT INTO employee_roles VALUES (1, '[2024-01-01, 2025-01-01)', 'Senior Engineer');

-- Try to insert an overlapping role — the database rejects it
INSERT INTO employee_roles VALUES (1, '[2023-06-01, 2024-06-01)', 'Manager');
-- ERROR: conflicting key value violates exclusion constraint
```

Without temporal constraints, your app would need to check for overlaps manually — and hope no race condition slips through.

### Example: Subscription pricing with temporal foreign key

Prices change over time. Orders must reference a price that was valid when the order was placed:

```sql
CREATE TABLE subscription_plans (
  plan_id int NOT NULL,
  valid_during tstzrange NOT NULL,
  monthly_price decimal(8,2) NOT NULL,
  PRIMARY KEY (plan_id, valid_during WITHOUT OVERLAPS)
);

CREATE TABLE subscriptions (
  id serial PRIMARY KEY,
  customer_id int NOT NULL,
  plan_id int NOT NULL,
  active_during tstzrange NOT NULL,
  FOREIGN KEY (plan_id, PERIOD active_during)
    REFERENCES subscription_plans (plan_id, PERIOD valid_during)
);

-- Plan costs $10/mo in 2024, $15/mo in 2025
INSERT INTO subscription_plans VALUES (1, '[2024-01-01, 2025-01-01)', 10.00);
INSERT INTO subscription_plans VALUES (1, '[2025-01-01, 2026-01-01)', 15.00);

-- Customer subscribes during Q1 2024 — valid (falls within $10 plan period)
INSERT INTO subscriptions (customer_id, plan_id, active_during)
VALUES (42, 1, '[2024-01-01, 2024-04-01)');

-- Customer tries to subscribe during a period with no plan — rejected
INSERT INTO subscriptions (customer_id, plan_id, active_during)
VALUES (42, 1, '[2026-06-01, 2026-12-01)');
-- ERROR: violates foreign key constraint
```

The database guarantees you can never create a subscription referencing a plan period that doesn't exist. No application-level validation needed.

---

## Summary

- **uuidv7()** — time-ordered UUIDs for better index behavior.
- **Virtual generated columns** — default in PG18; compute on read, save space.
- **RETURNING OLD/NEW** — audit and diff in one statement.
- **Temporal constraints** — PRIMARY KEY and FK over time ranges with WITHOUT OVERLAPS and PERIOD.
