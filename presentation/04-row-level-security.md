# Part 4: Row-Level Security (RLS)

**Narrative:** Stop filtering data in your app code. Let the database enforce who sees what.

**Running demos:** All SQL demos can be run via Docker Compose (commands shown below). Alternatively, connect to psql with `./scripts/run-demo.sh` and use `\i /demos/.../filename.sql` to run demos interactively.

---

## The problem RLS solves

Most apps filter data in application code:

```python
# Every query in every endpoint, every service, every cron job...
def get_tickets(user):
    return db.query("SELECT * FROM tickets WHERE tenant_id = %s", user.tenant_id)
```

This works until someone writes a query without the filter — and now one tenant can see another tenant's data. It's the most common data leak pattern in multi-tenant SaaS apps.

**Row-Level Security** moves that filter into the database. Every query against the table is automatically filtered, no matter who or what runs it — your app, a cron job, a psql session, a new microservice.

---

## How it works — three steps

### Step 1: Enable RLS on the table

```sql
ALTER TABLE tickets ENABLE ROW LEVEL SECURITY;
```

Once enabled, the default is **deny all** — no rows are visible to non-owner roles until you create policies. The table owner (usually `postgres`) bypasses RLS by default.

### Step 2: Create a policy

A policy is a `WHERE` clause that Postgres silently appends to every query:

```sql
CREATE POLICY tenant_isolation ON tickets
  FOR ALL                        -- applies to SELECT, INSERT, UPDATE, DELETE
  USING (tenant_id = current_user);  -- only see rows where tenant_id matches your role
```

Think of `USING` as an invisible `WHERE` that's always there. Every `SELECT`, `UPDATE`, and `DELETE` against `tickets` now behaves as if `WHERE tenant_id = current_user` was added.

### Step 3 (optional): Protect writes with WITH CHECK

`USING` controls what you can *read*. `WITH CHECK` controls what you can *write*:

```sql
CREATE POLICY tenant_isolation ON tickets
  FOR ALL
  USING (tenant_id = current_user)       -- can only see your rows
  WITH CHECK (tenant_id = current_user); -- can only insert/update your rows
```

If `WITH CHECK` is omitted, it defaults to the same expression as `USING`. So the policy above is equivalent to just `USING (tenant_id = current_user)` — inserts and updates are also restricted.

---

## Demo

**File:** `demos/04-rls/01-row-level-security.sql`

**Run demo:**
```bash
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/04-rls/01-row-level-security.sql
```

The demo walks through:

1. **Default deny** — Enable RLS with no policies. Table owner sees everything; tenant roles see nothing.
2. **Tenant isolation** — Add a `USING (tenant_id = current_user)` policy. Each tenant only sees their own rows.
3. **Write protection** — Alice tries to insert a ticket as Bob. The database rejects it.
4. **Admin override** — A `support_admin` role gets a `USING (true)` policy and sees all rows.
5. **Layered policies** — Public tickets (`is_public = true`) are visible to everyone, stacked on top of tenant isolation.
6. **EXPLAIN shows the filter** — The RLS filter appears in the query plan so you can verify it's active.

---

## Real-world examples

### Multi-tenant SaaS — session-based tenant ID

Most apps don't use one Postgres role per tenant. Instead, they set a session variable and reference it in the policy:

```sql
-- Policy: filter by a session variable set at connection time
CREATE POLICY tenant_isolation ON tickets
  FOR ALL
  USING (tenant_id = current_setting('app.tenant_id'));

-- In your app's connection middleware (runs once per request):
SET app.tenant_id = '7f3a9c2b-...';  -- from the authenticated JWT

-- Now every query on this connection is automatically filtered:
SELECT * FROM tickets;  -- only sees this tenant's tickets
```

This is how Supabase, Citus, and most multi-tenant Postgres apps implement RLS.

### HR system — employees see their own records, managers see their team

```sql
CREATE POLICY own_records ON payroll
  FOR SELECT
  USING (employee_id = current_setting('app.employee_id')::int);

CREATE POLICY manager_sees_team ON payroll
  FOR SELECT
  TO managers  -- only applies to the 'managers' role
  USING (department_id = current_setting('app.department_id')::int);
```

Multiple policies on the same table combine with **OR** (for the same command). So a manager can see their own records *or* their department's records.

### Medical records — role-based + patient consent

```sql
-- Doctors see records for patients assigned to them
CREATE POLICY doctor_access ON medical_records
  FOR SELECT
  TO doctors
  USING (attending_doctor_id = current_setting('app.doctor_id')::int);

-- Patients see only their own records
CREATE POLICY patient_access ON medical_records
  FOR SELECT
  TO patients
  USING (patient_id = current_setting('app.patient_id')::int);

-- Billing can see records but only the non-clinical columns
-- (combine with column-level GRANT to restrict which columns)
CREATE POLICY billing_access ON medical_records
  FOR SELECT
  TO billing_staff
  USING (true);  -- can see all rows, but GRANT restricts columns
```

### Shared documents — owner + explicit shares

```sql
CREATE POLICY doc_owner ON documents
  FOR ALL
  USING (owner_id = current_setting('app.user_id')::int);

CREATE POLICY doc_shared ON documents
  FOR SELECT
  USING (
    id IN (
      SELECT document_id FROM document_shares
      WHERE shared_with_user_id = current_setting('app.user_id')::int
    )
  );
```

The owner has full access. Other users can read documents explicitly shared with them. Two policies, same table, combined with OR.

---

## Key things to know

| Topic | Detail |
|-------|--------|
| **Default deny** | RLS enabled + no policies = no rows visible (except to table owner) |
| **Table owner bypass** | The role that owns the table bypasses RLS. Use `ALTER TABLE ... FORCE ROW LEVEL SECURITY` to prevent this. |
| **Multiple policies = OR** | For the same command (e.g. SELECT), multiple policies combine with OR. A row is visible if *any* policy allows it. |
| **Per-command policies** | Use `FOR SELECT`, `FOR INSERT`, `FOR UPDATE`, `FOR DELETE` to apply different rules to different operations. |
| **Performance** | RLS adds a filter to every query. If the filter column is indexed, the cost is negligible. If not, it's a seq scan filter. |
| **EXPLAIN shows it** | Run `EXPLAIN` to see the RLS filter in the query plan — useful for verifying and debugging. |
| **Superuser bypass** | Superusers always bypass RLS. Don't connect your app as a superuser. |

---

## Summary

- RLS moves access control from app code into the database — one policy, enforced everywhere.
- Enable with `ALTER TABLE ... ENABLE ROW LEVEL SECURITY`, then create policies with `USING` (reads) and `WITH CHECK` (writes).
- Use `current_setting('app.tenant_id')` for session-based multi-tenancy (most common pattern).
- Multiple policies on the same table combine with OR — layer tenant isolation, public access, and admin overrides.
- Always check with `EXPLAIN` that the filter is active and indexed.
