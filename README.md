# searchengine

A from-scratch information retrieval engine: a custom tokenizer, an
inverted index with positional postings, and pluggable **TF-IDF** /
**BM25** ranking — served over a clean FastAPI backend.

The point of this project is the algorithms, not the framework. The
entire `searchengine.core` package is plain Python with zero
dependency on FastAPI, HTTP, or any I/O framework. It is fully
importable and unit-testable on its own; the API is a thin adapter
on top of it.

```
┌─────────────────────────┐        ┌──────────────────────────────┐
│     searchengine.api    │        │     searchengine.persistence  │
│  FastAPI routes,        │        │  JSON save/load to disk       │
│  Pydantic schemas       │        │                                │
└────────────┬─────────────┘        └───────────────┬────────────────┘
             │                                       │
             ▼                                       ▼
┌─────────────────────────────────────────────────────────────────┐
│                        searchengine.core                         │
│                  (pure Python, no framework deps)                │
│                                                                    │
│   Tokenizer ──▶ InvertedIndex ──▶ QueryEngine (BM25 / TF-IDF)     │
│       ▲               ▲                                          │
│       │               │                                          │
│  (same config    Document loader                                 │
│   used for both   (.txt / .md files)                             │
│   docs & queries)                                                │
└─────────────────────────────────────────────────────────────────┘
```

## Why this project

Most "search engine" demos either wrap Elasticsearch/Whoosh or do
naive substring matching. This one implements the actual algorithms
that production search engines are built on:

- **Inverted index** with positional postings (not just term counts),
  which is what makes phrase queries possible.
- **BM25** (Okapi BM25 — the ranking function behind classic
  Lucene/Elasticsearch defaults), implemented from the Robertson–
  Sparck Jones formula, not pulled from a library.
- **TF-IDF**, implemented alongside BM25 specifically so the two can
  be compared head-to-head — see `scripts/benchmark.py`, which
  demonstrates BM25's term-frequency *saturation* property: a
  document that repeats a keyword 30 times scores roughly **10x**
  higher than a naturally-written document under TF-IDF, but only
  about **1.4x** higher under BM25.

## Features

- Custom tokenizer: lowercasing, stopword removal, lightweight
  suffix-stripping stemmer (hand-written, no NLTK dependency)
- Inverted index with positional postings (supports phrase queries)
- Boolean queries: AND / OR / NOT
- Phrase queries: exact ordered sequence matching
- Pluggable ranking: swap BM25 ↔ TF-IDF per-request or as the default
- File ingestion (.txt / .md) or JSON documents via the API
- JSON-based persistence (index survives restarts; no `pickle`, so
  index files are safe to load without a code-execution risk)
- 110 tests, 97% coverage, fully typed (mypy clean), linted (ruff clean)
- Dockerized; GitHub Actions CI runs lint + types + tests on every push

## Quickstart

```bash
# Install (editable install with dev dependencies)
pip install -e ".[dev]"

# Run the test suite
pytest

# Run the API
uvicorn searchengine.api.app:app --reload
# -> open http://127.0.0.1:8000/docs for interactive Swagger UI

# Run the BM25 vs TF-IDF benchmark
python scripts/benchmark.py
```

### Try it with the sample corpus

```bash
curl -X POST http://127.0.0.1:8000/ingest/directory \
  -H "Content-Type: application/json" \
  -d '{"directory": "data/sample_corpus"}'

curl "http://127.0.0.1:8000/search?q=inverted+index+ranking"
```

### Use the core engine directly (no HTTP at all)

```python
from searchengine.core.document import Document
from searchengine.core.index import InvertedIndex
from searchengine.core.query import QueryEngine
from searchengine.core.ranking import BM25Ranker

index = InvertedIndex()
index.add_document(Document(doc_id="d1", title="Cats", text="Cats are independent pets."))
index.add_document(Document(doc_id="d2", title="Dogs", text="Dogs are loyal companions."))

engine = QueryEngine(index, ranker=BM25Ranker())
for hit in engine.search("loyal pets"):
    print(hit.doc_id, hit.score, hit.title)
```

## API reference

| Method | Path                  | Description                                  |
|--------|------------------------|-----------------------------------------------|
| GET    | `/`                    | Service metadata                              |
| GET    | `/stats`               | Index statistics (doc count, vocab size, ...) |
| POST   | `/documents`           | Index (or re-index) a single document         |
| GET    | `/documents/{doc_id}`  | Retrieve a stored document                    |
| DELETE | `/documents/{doc_id}`  | Remove a document from the index              |
| POST   | `/ingest/directory`    | Bulk-index .txt/.md files from a directory    |
| GET    | `/search`              | Free-text ranked search (BM25 by default)     |
| POST   | `/search/boolean`      | AND / OR / NOT boolean query                  |
| POST   | `/search/phrase`       | Exact phrase query                            |
| PUT    | `/config/ranker`       | Switch the default ranker (bm25 / tfidf)      |

Full interactive docs (request/response schemas, try-it-out) are
available at `/docs` once the server is running.

## Algorithm notes

### Inverted index

For each term, the index stores a postings list mapping `doc_id ->`
the list of token positions where that term occurs. Storing
positions (not just a count) is what enables phrase queries: to check
whether "machine learning" appears as an exact phrase, the engine
verifies that "learning" occurs at position `p+1` everywhere "machine"
occurs at position `p`, within the same document.

### Ranking: TF-IDF vs BM25

Both rankers implement the same interface (`Ranker.score_term`,
`Ranker.idf`) so they're directly interchangeable.

**TF-IDF**: `score(d, q) = Σ tf(t, d) · idf(t)`, where
`idf(t) = ln(N / df(t))`. Simple, but term frequency scales the score
*linearly* — a document that repeats a term 30 times scores roughly
30x higher on that term than one mentioning it once, regardless of
document length.

**BM25**: `score(d, q) = Σ idf(t) · tf(t,d)·(k1+1) / (tf(t,d) + k1·(1 - b + b·|d|/avgdl))`.
The denominator makes term frequency *saturate* — additional
occurrences keep adding score, but with rapidly diminishing returns —
and normalizes for document length via `avgdl`. This is closer to how
people actually judge relevance: mentioning a term 30 times in a short
document isn't 30x more relevant than mentioning it once.

Run `python scripts/benchmark.py` to see this difference measured
directly on a small constructed corpus.

### Complexity

Let `n` = document count, `L` = average document length, `df(t)` =
document frequency of term `t`.

| Operation                     | Complexity                                  |
|--------------------------------|----------------------------------------------|
| Index one document             | O(L)                                         |
| Build full index               | O(n · L)                                     |
| Single-term lookup             | O(1) + O(df(t)) to iterate postings          |
| Free-text ranked search (k terms) | O(Σ df(t) for t in query) — not O(n)     |
| Boolean AND/OR (k terms)       | O(Σ df(t) for t in terms)                    |
| Phrase query (k terms)         | O(Σ df(t)) + O(df) for positional check      |

Free-text search is **not** O(n) in the total collection size:
documents containing none of the query terms are never visited,
because the inverted index lets the engine jump straight to candidate
documents via the postings lists.

## Project layout

```
src/searchengine/
  core/            Pure-Python engine: tokenizer, index, ranking, query, loader
  api/             FastAPI app, Pydantic schemas, app state
  persistence/     JSON index serialization
tests/
  core/            Unit tests for the algorithmic core
  api/             HTTP-level tests via FastAPI's TestClient
  test_persistence.py
scripts/
  benchmark.py     BM25 vs TF-IDF comparison + throughput benchmark
data/sample_corpus/  Small demo corpus for trying out the API
```

## Development

```bash
pytest                                    # run tests
pytest --cov=searchengine --cov-report=term-missing  # with coverage
ruff check src tests                      # lint
mypy src                                  # type-check
```

## Design decisions worth noting

- **`core` has zero framework dependency.** Tests for the actual
  algorithms (`tests/core/`) never import FastAPI, so they run in
  milliseconds and the engine could be reused outside an HTTP
  context entirely.
- **Persistence uses JSON, not `pickle`.** Deserializing untrusted
  pickled data is a known code-execution risk; an index file is
  exactly the kind of artifact that might be copied between machines.
- **The same `Tokenizer` instance/config is used for indexing and
  querying.** If a document is stemmed at index time but a query
  isn't stemmed at search time, matching silently degrades — this is
  a common real-world bug this design avoids by construction.
- **Re-indexing a `doc_id` replaces it cleanly** rather than leaving
  stale postings behind, so the index stays consistent under updates.

## Known limitations

- The stemmer is a simplified, hand-written suffix stripper, not a
  full Porter/Snowball implementation — it handles common cases
  (plurals, `-ing`/`-ed`, common derivational suffixes) but will miss
  some irregular forms (e.g. "happily" is not reduced to "happy").
  This is a deliberate scope cut to keep the logic auditable; see
  `tests/core/test_tokenizer.py` for documented edge cases.
- The index is in-memory with JSON-file persistence — fine for demo
  and personal-scale corpora, but it doesn't shard or scale to a
  distributed setting the way a production search engine would.
