-- Demo: Row-Level Security (RLS) — database-enforced access control
-- Run: \i /demos/04-rls/01-row-level-security.sql

----------------------------------------------------------------------
-- Setup: create roles and a multi-tenant table
----------------------------------------------------------------------
\echo '=== Setup: roles and multi-tenant table ==='

-- Clean up from previous runs
DROP TABLE IF EXISTS tickets CASCADE;
DROP ROLE IF EXISTS alice;
DROP ROLE IF EXISTS bob;
DROP ROLE IF EXISTS support_admin;

CREATE ROLE alice LOGIN PASSWORD 'alice';
CREATE ROLE bob LOGIN PASSWORD 'bob';
CREATE ROLE support_admin LOGIN PASSWORD 'admin';

CREATE TABLE tickets (
  id serial PRIMARY KEY,
  tenant_id text NOT NULL,
  title text NOT NULL,
  status text NOT NULL DEFAULT 'open',
  is_public boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO tickets (tenant_id, title, status, is_public) VALUES
  ('alice', 'Login page broken',       'open',     false),
  ('alice', 'Feature request: dark mode', 'open',  true),
  ('alice', 'Billing question',        'resolved', false),
  ('bob',   'API returns 500',         'open',     false),
  ('bob',   'Docs typo on page 12',    'resolved', true),
  ('bob',   'Cannot reset password',   'open',     false);

-- Grant access so our roles can query the table
GRANT SELECT, INSERT, UPDATE, DELETE ON tickets TO alice, bob, support_admin;
GRANT USAGE, SELECT ON SEQUENCE tickets_id_seq TO alice, bob;

----------------------------------------------------------------------
-- 1. Enable RLS — default deny (no policies = no rows visible)
----------------------------------------------------------------------
\echo ''
\echo '=== 1. Enable RLS — default deny ==='
ALTER TABLE tickets ENABLE ROW LEVEL SECURITY;

\echo 'As postgres (table owner, bypasses RLS):'
SELECT id, tenant_id, title FROM tickets;

\echo ''
\echo 'As alice (no policies yet = sees NOTHING):'
SET ROLE alice;
SELECT id, tenant_id, title FROM tickets;
RESET ROLE;

----------------------------------------------------------------------
-- 2. Tenant isolation policy — each tenant sees only their own rows
----------------------------------------------------------------------
\echo ''
\echo '=== 2. Tenant isolation policy ==='
CREATE POLICY tenant_isolation ON tickets
  FOR ALL
  USING (tenant_id = current_user);

\echo 'As alice (sees only her tickets):'
SET ROLE alice;
SELECT id, tenant_id, title, status FROM tickets;
RESET ROLE;

\echo ''
\echo 'As bob (sees only his tickets):'
SET ROLE bob;
SELECT id, tenant_id, title, status FROM tickets;
RESET ROLE;

----------------------------------------------------------------------
-- 3. Insert protection — WITH CHECK prevents cross-tenant writes
----------------------------------------------------------------------
\echo ''
\echo '=== 3. Insert protection — cannot create tickets for another tenant ==='
SET ROLE alice;
\echo 'Alice tries to insert a ticket as bob:'
INSERT INTO tickets (tenant_id, title) VALUES ('bob', 'Hacked ticket');
\echo '^ Expect: ERROR (new row violates row-level security policy)'
RESET ROLE;

\echo ''
\echo 'Alice inserts her own ticket (succeeds):'
SET ROLE alice;
INSERT INTO tickets (tenant_id, title) VALUES ('alice', 'New feature idea');
SELECT id, tenant_id, title FROM tickets WHERE title = 'New feature idea';
RESET ROLE;

----------------------------------------------------------------------
-- 4. Admin policy — support_admin sees everything
----------------------------------------------------------------------
\echo ''
\echo '=== 4. Admin sees all rows ==='
CREATE POLICY admin_full_access ON tickets
  FOR ALL
  TO support_admin
  USING (true);

SET ROLE support_admin;
SELECT id, tenant_id, title, status FROM tickets;
RESET ROLE;

----------------------------------------------------------------------
-- 5. Public tickets — anyone can see tickets marked is_public
----------------------------------------------------------------------
\echo ''
\echo '=== 5. Public tickets visible to all tenants ==='
CREATE POLICY public_tickets ON tickets
  FOR SELECT
  USING (is_public = true);

\echo 'As alice (sees her own + all public tickets):'
SET ROLE alice;
SELECT id, tenant_id, title, is_public FROM tickets;
RESET ROLE;

----------------------------------------------------------------------
-- 6. EXPLAIN shows the policy filter
----------------------------------------------------------------------
\echo ''
\echo '=== 6. EXPLAIN shows RLS filter in query plan ==='
SET ROLE alice;
EXPLAIN (COSTS OFF) SELECT * FROM tickets;
RESET ROLE;

----------------------------------------------------------------------
-- Cleanup
----------------------------------------------------------------------
\echo ''
\echo '=== Cleanup ==='
DROP TABLE tickets CASCADE;
DROP ROLE alice;
DROP ROLE bob;
DROP ROLE support_admin;
