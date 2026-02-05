-- Shared seed data for Code Jam demos.
-- Source from psql with: \i /demos/00-seed-data.sql
-- Individual demo scripts are self-contained; this file provides optional
-- reference data (e.g. regions, categories) that some demos may use.

-- Regions and categories for sales/analytics demos
CREATE TABLE IF NOT EXISTS seed_regions (region text PRIMARY KEY);
INSERT INTO seed_regions (region) VALUES
  ('north'), ('south'), ('east'), ('west'), ('central')
ON CONFLICT (region) DO NOTHING;

CREATE TABLE IF NOT EXISTS seed_categories (category text PRIMARY KEY);
INSERT INTO seed_categories (category) VALUES
  ('electronics'), ('clothing'), ('food'), ('books'), ('home')
ON CONFLICT (category) DO NOTHING;
