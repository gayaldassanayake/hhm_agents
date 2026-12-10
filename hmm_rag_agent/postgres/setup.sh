#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <dataset-repo-dir>" >&2
  exit 2
fi
REPO="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
CONFIG="$HERE/../Config.toml"

cfg() {
  [ -f "$CONFIG" ] || return 0
  sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"(.*)\"[[:space:]]*$/\1/p" "$CONFIG" | head -n 1
}

export HHM_PG_PASSWORD="${HHM_PG_PASSWORD:-$(openssl rand -hex 16)}"
READER_PASSWORD="${HHM_PG_READER_PASSWORD:-$(cfg postgresPassword)}"
export SALESFORCE_BASE_URL="${SALESFORCE_BASE_URL:-$(cfg salesforceBaseUrl)}"
export SALESFORCE_CLIENT_ID="${SALESFORCE_CLIENT_ID:-$(cfg salesforceClientId)}"
export SALESFORCE_CLIENT_SECRET="${SALESFORCE_CLIENT_SECRET:-$(cfg salesforceClientSecret)}"

for v in READER_PASSWORD SALESFORCE_BASE_URL SALESFORCE_CLIENT_ID SALESFORCE_CLIENT_SECRET; do
  [ -n "${!v}" ] || { echo "missing value for $v (env or Config.toml)" >&2; exit 1; }
done
case "$READER_PASSWORD" in *"'"*) echo "reader password must not contain a single quote" >&2; exit 1;; esac

[ -n "${SSL_CERT_FILE:-}" ] || { [ -f /etc/ssl/cert.pem ] && export SSL_CERT_FILE=/etc/ssl/cert.pem; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
LINK_SQL="$TMP/link.sql"

# --dry-run makes the loader read-only: it writes the link SQL only if the dataset is already in the org.
python3 -I "$REPO/salesforce/load_salesforce.py" --dry-run \
  --data "$REPO/full-scale/salesforce" --link-sql "$LINK_SQL"
[ -s "$LINK_SQL" ] || { echo "link SQL was not produced; the full-scale dataset is not in the org" >&2; exit 1; }

set +e
python3 -I "$HERE/check_org_duplicates.py" "$REPO/full-scale/salesforce"
CHECK=$?
set -e
if [ "$CHECK" -ne 0 ]; then
  echo "WARNING: the org holds records sharing a name with the dataset, so the link SQL may map ids wrongly (see counts above)." >&2
  exit 1
fi

cd "$HERE"
docker compose up -d
until docker compose exec -T postgres pg_isready -U hhm -d hhm >/dev/null 2>&1; do sleep 1; done
sleep 2
until docker compose exec -T postgres pg_isready -U hhm -d hhm >/dev/null 2>&1; do sleep 1; done

psql_hhm() { docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -q -U hhm -d hhm "$@"; }

psql_hhm < "$REPO/full-scale/postgresql/hhm_consulting.sql"

echo "link SQL statements: $(grep -c '^UPDATE' "$LINK_SQL")"
psql_hhm < "$LINK_SQL"

psql_hhm <<SQL
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'hhm_reader') THEN
    CREATE ROLE hhm_reader LOGIN;
  END IF;
END
\$\$;
ALTER ROLE hhm_reader PASSWORD '$READER_PASSWORD';
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM hhm_reader;
GRANT CONNECT ON DATABASE hhm TO hhm_reader;
GRANT USAGE ON SCHEMA public TO hhm_reader;
GRANT SELECT ON transactions, consultants TO hhm_reader;
SQL

"$HERE/setup_vectors.sh"

echo "done"
