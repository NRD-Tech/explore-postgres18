# Part 5: Snowflake Row Access Policies (Row-Level Security)

**Narrative:** Bring row-level security to Snowflake — filter who sees what at the database layer using row access policies.

**Prerequisites:** Snowflake account on **Enterprise Edition or higher**. Row access policies are not available on Standard Edition.

---

## The problem (same as Postgres RLS)

Most apps filter data in application code. One missed filter and one tenant can see another’s data. **Row access policies** move that logic into the database: every query against the table is filtered by the policy, no matter who runs it — your app, a worksheet, a task, or a consumer.

---

## How it works — three steps

### Step 1: Create a row access policy

A row access policy is a **schema-level object** with a signature (columns it needs) and a **boolean expression**. Rows are visible only when the expression returns `TRUE`.

```sql
CREATE OR REPLACE ROW ACCESS POLICY tenant_isolation AS (tenant_id VARCHAR)
  RETURNS BOOLEAN -> tenant_id = CURRENT_ROLE();
```

The signature `(tenant_id VARCHAR)` declares which table columns are passed into the policy. The body (after `->`) is the condition. Here, a row is visible only when `tenant_id` equals the current role.

### Step 2: Apply the policy to a table (or view)

Bind the policy to one or more columns on the table. Those columns supply the policy arguments.

```sql
ALTER TABLE tickets ADD ROW ACCESS POLICY tenant_isolation ON (tenant_id);
```

One policy can be applied to **multiple tables and views** — define once, reuse everywhere.

### Step 3: Grant privileges

Users need **SELECT** (or other privileges) on the table. The policy then filters which rows they see. The role that **owns** the policy needs access to any mapping tables or objects used inside the policy (see below).

---

## Important difference vs Postgres RLS

| Aspect | Postgres RLS | Snowflake row access policies |
|--------|----------------|--------------------------------|
| **Reads** | Policy filters SELECT (via `USING`) | Policy filters SELECT and which rows are considered in UPDATE/DELETE/MERGE |
| **Writes** | `WITH CHECK` can block INSERT/UPDATE to rows you’re not allowed to see | **Policies do not block INSERT.** They do not stop you from updating or deleting rows you *can* see. |
| **Default** | RLS on + no policy = deny all (except owner) | No policy = no filtering; add policy to get filtering |
| **Evaluation** | Uses the role of the query executor | Uses the **policy owner’s** role (so mapping tables can be hidden from query operator) |
| **Session context** | `current_setting('app.tenant_id')` | Typically `CURRENT_ROLE()`, `CURRENT_USER()`, or mapping tables; no arbitrary session vars in policy |

**Bottom line:** In Snowflake, row access policies control **visibility** of rows (reads and which rows are affected by DML). They do **not** enforce “you may only insert/update rows where tenant_id = X.” For strict write rules, enforce in the app or with other mechanisms (e.g. triggers, stored procedures).

---

## Context functions

Policies use **context functions** to know who is running the query:

| Function | Use case |
|----------|----------|
| `CURRENT_ROLE()` | Exact role name (no hierarchy). Simple “role name equals column” checks. |
| `IS_ROLE_IN_SESSION(role_name)` | Role hierarchy: TRUE if that role (or a descendant) is in the session. Prefer this for RBAC. |
| `CURRENT_USER()` | Login name. Good for “owner_id = current user” or per-user access. |
| `IS_DATABASE_ROLE_IN_SESSION(db_role)` | Database roles (e.g. in shares). Use when sharing policy-protected data. |

Example — only `it_admin` (or a role that has it in session) sees the row:

```sql
CREATE OR REPLACE ROW ACCESS POLICY rap_it AS (empl_id VARCHAR)
  RETURNS BOOLEAN -> 'it_admin' = CURRENT_ROLE();
```

With role hierarchy:

```sql
CREATE OR REPLACE ROW ACCESS POLICY rap_it AS (empl_id VARCHAR)
  RETURNS BOOLEAN -> IS_ROLE_IN_SESSION('it_admin');
```

---

## Multi-tenant SaaS — role- or user-based

**Option 1: One role per tenant (or per “tenant context”)**  
If each connection uses a role that identifies the tenant (e.g. `ROLE_TENANT_ACME`):

```sql
CREATE OR REPLACE ROW ACCESS POLICY tenant_isolation AS (tenant_id VARCHAR)
  RETURNS BOOLEAN -> tenant_id = CURRENT_ROLE();

ALTER TABLE tickets ADD ROW ACCESS POLICY tenant_isolation ON (tenant_id);
```

**Option 2: Column stores user/tenant and you use CURRENT_USER**  
If a column stores the Snowflake username (e.g. `owner_id` or `tenant_id` mapped to user):

```sql
CREATE OR REPLACE ROW ACCESS POLICY user_owns_row AS (owner_id VARCHAR)
  RETURNS BOOLEAN -> owner_id = CURRENT_USER();

ALTER TABLE documents ADD ROW ACCESS POLICY user_owns_row ON (owner_id);
```

**Option 3: Mapping table (tenant → who can see it)**  
When “who can see this row” is in another table (e.g. tenant_id → list of roles or users), use a mapping table inside the policy (see below).

Snowflake does **not** support arbitrary session variables like Postgres `current_setting('app.tenant_id')`. You design around **CURRENT_ROLE()**, **CURRENT_USER()**, or mapping tables.

---

## Mapping table — regional / delegated access

Use a **mapping table** when access depends on role + attribute (e.g. sales manager → regions).

Example: table `sales(region, revenue, ...)`. Mapping table says which role can see which region:

```sql
CREATE TABLE security.sales_manager_regions (
  sales_manager VARCHAR,
  region VARCHAR
);

-- Policy: executives see all; managers see only their regions per mapping table
CREATE OR REPLACE ROW ACCESS POLICY security.sales_policy AS (sales_region VARCHAR)
  RETURNS BOOLEAN ->
    'sales_executive_role' = CURRENT_ROLE()
    OR EXISTS (
      SELECT 1 FROM security.sales_manager_regions
      WHERE sales_manager = CURRENT_ROLE() AND region = sales_region
    );

ALTER TABLE sales ADD ROW ACCESS POLICY security.sales_policy ON (region);
```

Keep the mapping table in the **same database** as the protected table, especially if you use `IS_DATABASE_ROLE_IN_SESSION()`. The policy runs with the **policy owner’s** privileges, so the query operator does not need SELECT on the mapping table.

---

## Admin override and layered logic

**Admin sees everything:** add a condition that allows a specific role to see all rows:

```sql
CREATE OR REPLACE ROW ACCESS POLICY tenant_isolation AS (tenant_id VARCHAR)
  RETURNS BOOLEAN ->
    IS_ROLE_IN_SESSION('support_admin')   -- admins see all
    OR tenant_id = CURRENT_ROLE();        -- others see own tenant only

ALTER TABLE tickets ADD ROW ACCESS POLICY tenant_isolation ON (tenant_id);
```

**Public rows + tenant rows:** e.g. “everyone sees public rows; tenants also see their own”:

```sql
CREATE OR REPLACE ROW ACCESS POLICY tickets_visible AS (tenant_id VARCHAR, is_public BOOLEAN)
  RETURNS BOOLEAN ->
    is_public = TRUE
    OR tenant_id = CURRENT_ROLE();

ALTER TABLE tickets ADD ROW ACCESS POLICY tickets_visible ON (tenant_id, is_public);
```

Multiple conditions in one policy are combined with **OR** (any condition TRUE → row visible).

---

## Privileges and governance

| Privilege | Purpose |
|-----------|---------|
| **CREATE ROW ACCESS POLICY** | Create policies in a schema (e.g. schema owner or governance role). |
| **APPLY ROW ACCESS POLICY** | Attach or drop a policy on a table/view. Often granted to a central security or data team. |
| **OWNERSHIP** | Full control; policy runs with this role’s privileges (least-privilege consideration). |

Typical flow:

1. Security/governance role creates the policy.
2. Ownership is transferred to a role that has minimal access (e.g. only to mapping tables needed by the policy).
3. Same or another role is granted APPLY and attaches the policy to tables/views.

---

## Performance and EXPLAIN

- **Simple policies** (e.g. `CURRENT_ROLE() = col`) have low overhead.
- **Mapping table lookups** (e.g. `EXISTS (SELECT 1 FROM mapping_table ...)`) can be costlier. Use **memoizable functions** to cache lookup results per query when possible.
- **Fewer policy arguments** help: Snowflake scans the bound columns; fewer arguments is generally better.
- **Clustering** on columns used in the policy filter can help on large tables.
- **EXPLAIN** shows when a row access policy is applied: look for `DynamicSecureView` and `"TABLE_NAME (+ RowAccessPolicy)"` in the plan.

```sql
EXPLAIN SELECT * FROM tickets;
-- operation: DynamicSecureView, objects: "TICKETS (+ RowAccessPolicy)"
```

---

## Limitations to know

- **Enterprise Edition or higher** required.
- **No INSERT filtering** — policies do not prevent inserting rows; they only filter which rows are visible for SELECT and which rows are affected by UPDATE/DELETE/MERGE.
- **Same column** cannot be in both a row access policy and a **masking policy** on the same table/view.
- **Materialized views:** You cannot add a row access policy to a table that has a materialized view on it, or create a materialized view on a table that has a row access policy. Use **dynamic tables** if you need policy-protected base data and derived objects.
- **External tables** cannot be used as mapping tables; use regular tables in the same database.
- **CHANGES** clause on a view with a row access policy is not supported.

---

## Summary

- **Row access policies** in Snowflake filter which rows are visible on SELECT and which rows are touched by UPDATE/DELETE/MERGE. They do not restrict INSERT.
- Define with `CREATE ROW ACCESS POLICY ... AS (cols) RETURNS BOOLEAN -> expression`, then `ALTER TABLE ... ADD ROW ACCESS POLICY policy_name ON (columns)`.
- Use **CURRENT_ROLE()**, **IS_ROLE_IN_SESSION()**, or **CURRENT_USER()** for identity; use **mapping tables** for role-to-attribute (e.g. region) rules.
- One policy can be applied to many tables/views. Policy runs with the **policy owner’s** role.
- Prefer simple expressions and memoizable functions over heavy subqueries; check EXPLAIN for `DynamicSecureView` to confirm the policy is applied.
