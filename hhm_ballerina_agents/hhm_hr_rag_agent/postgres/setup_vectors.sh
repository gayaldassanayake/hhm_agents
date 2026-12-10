#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CONFIG="$HERE/../Config.toml"

cfg() {
  [ -f "$CONFIG" ] || return 0
  sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"(.*)\"[[:space:]]*$/\1/p" "$CONFIG" | head -n 1
}

INDEXER_PASSWORD="${HHM_PG_INDEXER_PASSWORD:-$(cfg vectorStorePassword)}"
[ -n "$INDEXER_PASSWORD" ] || { echo "missing value for vectorStorePassword (env HHM_PG_INDEXER_PASSWORD or Config.toml)" >&2; exit 1; }
case "$INDEXER_PASSWORD" in *"'"*) echo "indexer password must not contain a single quote" >&2; exit 1;; esac

export HHM_PG_PASSWORD="${HHM_PG_PASSWORD:-unused}"
cd "$HERE"

docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -q -U hhm -d hhm <<SQL
CREATE EXTENSION IF NOT EXISTS vector;
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'hhm_indexer') THEN
    CREATE ROLE hhm_indexer LOGIN;
  END IF;
END
\$\$;
ALTER ROLE hhm_indexer PASSWORD '$INDEXER_PASSWORD';
ALTER ROLE hhm_indexer SET search_path = rag, public;
CREATE SCHEMA IF NOT EXISTS rag AUTHORIZATION hhm_indexer;
GRANT CONNECT ON DATABASE hhm TO hhm_indexer;
REVOKE ALL ON SCHEMA rag FROM PUBLIC;
REVOKE ALL ON SCHEMA rag FROM hhm_reader;
GRANT USAGE ON SCHEMA public TO hhm_indexer;
SQL

echo "vector store ready"
