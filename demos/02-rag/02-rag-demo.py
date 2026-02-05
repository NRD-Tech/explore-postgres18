#!/usr/bin/env python3
"""
End-to-end RAG demo: ingest documents into pgvector, then answer questions
using similarity search + OpenAI. Loads OPENAI_API_KEY from .env.
"""
from pathlib import Path
import os
import sys

import psycopg
from openai import OpenAI
from dotenv import load_dotenv

# Load .env: project root when run as demos/02-rag/02-rag-demo.py, or /app when in Docker
_script_dir = Path(__file__).resolve().parent
for candidate in (_script_dir.parent.parent / ".env", Path("/app/.env"), _script_dir / ".env"):
    if candidate.exists():
        load_dotenv(candidate)
        break
api_key = os.environ.get("OPENAI_API_KEY")
if not api_key:
    print("OPENAI_API_KEY not set. Add it to .env in the project root.", file=sys.stderr)
    sys.exit(1)

EMBEDDING_MODEL = "text-embedding-3-small"
CHAT_MODEL = "gpt-4o-mini"
DIM = 1536

SAMPLE_DOCS = [
    "PostgreSQL 18 adds asynchronous I/O, enabling concurrent reads and up to 3x faster sequential scans and VACUUM.",
    "B-tree skip scan in PG18 lets multi-column indexes be used even when you filter only on non-leading columns.",
    "pgvector stores embeddings in PostgreSQL and supports cosine distance, L2, and inner product for similarity search.",
    "Virtual generated columns in PG18 are computed at read time by default, saving storage and speeding writes.",
    "Temporal constraints with WITHOUT OVERLAPS enforce that no two rows with the same key have overlapping time ranges.",
    "RETURNING in PG18 supports OLD and NEW, so one UPDATE can return both previous and new values for auditing.",
]


def get_embedding(client: OpenAI, text: str) -> list[float]:
    r = client.embeddings.create(model=EMBEDDING_MODEL, input=text)
    return r.data[0].embedding


def ingest(conn: psycopg.Connection, client: OpenAI) -> None:
    print("Ingesting sample documents and storing embeddings in pgvector...")
    with conn.cursor() as cur:
        cur.execute("TRUNCATE documents RESTART IDENTITY")
        for content in SAMPLE_DOCS:
            emb = get_embedding(client, content)
            cur.execute(
                "INSERT INTO documents (content, embedding) VALUES (%s, %s::vector)",
                (content, emb),
            )
    conn.commit()
    print(f"Inserted {len(SAMPLE_DOCS)} documents.\n")


def query_rag(conn: psycopg.Connection, client: OpenAI, question: str) -> None:
    q_embedding = get_embedding(client, question)
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT id, content, 1 - (embedding <=> %s::vector) AS similarity
            FROM documents
            ORDER BY embedding <=> %s::vector
            LIMIT 3
            """,
            (q_embedding, q_embedding),
        )
        rows = cur.fetchall()
    if not rows:
        print("No documents in table. Run ingest first.")
        return
    print("Top 3 retrieved chunks:")
    for doc_id, content, sim in rows:
        print(f"  [{sim:.3f}] (id={doc_id}) {content[:80]}...")
    context = "\n\n".join(r[1] for r in rows)
    response = client.chat.completions.create(
        model=CHAT_MODEL,
        messages=[
            {"role": "system", "content": "Answer using only the provided context. If the context does not contain the answer, say so briefly."},
            {"role": "user", "content": f"Context:\n{context}\n\nQuestion: {question}"},
        ],
        max_tokens=300,
    )
    answer = response.choices[0].message.content
    print("\nRAG answer:\n", answer)


def main() -> None:
    if len(sys.argv) < 2 or sys.argv[1] not in ("ingest", "query"):
        print("Usage: poetry run python demos/02-rag/02-rag-demo.py ingest | query [question]")
        sys.exit(1)
    client = OpenAI(api_key=api_key)
    default_url = "postgresql://postgres:postgres@localhost:5432/codejam"
    conn = psycopg.connect(
        os.environ.get("DATABASE_URL", default_url),
        connect_timeout=5,
    )
    try:
        if sys.argv[1] == "ingest":
            ingest(conn, client)
        else:
            question = " ".join(sys.argv[2:]) if len(sys.argv) > 2 else "What is new in PostgreSQL 18?"
            query_rag(conn, client, question)
    finally:
        conn.close()


if __name__ == "__main__":
    main()
