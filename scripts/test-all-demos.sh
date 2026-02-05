#!/usr/bin/env bash
# Test script to verify all demos work correctly
set -e

cd "$(dirname "$0")/.."

echo "=== Starting PostgreSQL container ==="
docker compose up -d

echo "=== Waiting for PostgreSQL to be ready ==="
until docker compose exec -T postgres pg_isready -U postgres -d codejam > /dev/null 2>&1; do
  sleep 1
done

echo ""
echo "=== Testing Part 1: Indexing Demos ==="
for f in demos/01-indexing/*.sql; do
  echo "  Testing $(basename $f)..."
  docker compose exec -T postgres psql -U postgres -d codejam -f "/demos/01-indexing/$(basename $f)" > /dev/null 2>&1
done
echo "  ✓ All indexing demos passed"

echo ""
echo "=== Testing Part 2: RAG Setup ==="
docker compose exec -T postgres psql -U postgres -d codejam -f /demos/02-rag/01-pgvector-setup.sql > /dev/null 2>&1
echo "  ✓ pgvector setup complete"
echo "  Note: Run 'poetry run python demos/02-rag/02-rag-demo.py ingest' to test RAG ingestion"

echo ""
echo "=== Testing Part 3: PG18 Feature Demos ==="
for f in demos/03-pg18-features/*.sql; do
  echo "  Testing $(basename $f)..."
  docker compose exec -T postgres psql -U postgres -d codejam -f "/demos/03-pg18-features/$(basename $f)" > /dev/null 2>&1
done
echo "  ✓ All PG18 feature demos passed"

echo ""
echo "=== All SQL demos verified successfully! ==="
echo ""
echo "To run demos interactively:"
echo "  ./scripts/run-demo.sh"
echo ""
echo "To test RAG demo:"
echo "  poetry run python demos/02-rag/02-rag-demo.py ingest"
echo "  poetry run python demos/02-rag/02-rag-demo.py query 'Your question here'"
