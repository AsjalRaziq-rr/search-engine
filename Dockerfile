# syntax=docker/dockerfile:1
FROM python:3.12-slim AS base

WORKDIR /app

# Install dependencies first (separate layer) so code-only changes
# don't invalidate the dependency cache.
COPY pyproject.toml ./
COPY src ./src
RUN pip install --no-cache-dir .

COPY data ./data

EXPOSE 8000

ENV SEARCHENGINE_INDEX_PATH=/app/data/index.json

CMD ["uvicorn", "searchengine.api.app:app", "--host", "0.0.0.0", "--port", "8000"]
