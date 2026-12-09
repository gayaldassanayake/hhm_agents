# HMM RAG Agent

Answers questions from the source systems directly. This package currently holds the scaffold and the local Postgres setup.

## Local Postgres

Postgres 16 runs in Docker on `localhost:5434` (database `hhm`, owner `hhm`) and holds the full-scale HHM `transactions` and `consultants` tables with real Salesforce ids. A read-only role `hhm_reader` has SELECT on those two tables only.

```
git clone https://github.com/Nuvindu/sample-ai-agents <dataset-repo-dir>
./postgres/setup.sh <dataset-repo-dir>
```

The script reads the Salesforce settings and the reader password from `Config.toml`, starts the container, loads `full-scale/postgresql/hhm_consulting.sql`, applies the id link SQL and creates the reader role. It runs the dataset loader with `--dry-run --link-sql`, so it only reads from Salesforce and fails if the full-scale dataset is not already in the org. The loader is run with the system CA bundle (`SSL_CERT_FILE=/etc/ssl/cert.pem` when unset).

Settings (environment overrides `Config.toml`):

| Purpose | Environment variable | Config.toml key |
| --- | --- | --- |
| Salesforce org URL | `SALESFORCE_BASE_URL` | `salesforceBaseUrl` |
| Salesforce client id | `SALESFORCE_CLIENT_ID` | `salesforceClientId` |
| Salesforce client secret | `SALESFORCE_CLIENT_SECRET` | `salesforceClientSecret` |
| `hhm_reader` password | `HHM_PG_READER_PASSWORD` | `postgresPassword` |
| `hhm` owner password (default `hhm-local`) | `HHM_PG_PASSWORD` | |

## Run

```
bal run
```

## Evals

```
python3 evals/run_evals.py --url http://localhost:8001/chat
```

## Id linking findings

The link SQL had 741 statements: 150 Account id swaps in `transactions`, 150 in `consultants.client_ids`, and 441 Opportunity id swaps. After applying it, no placeholder ids remain (0 rows in `transactions` with a placeholder client or opportunity id, 0 `consultants.client_ids` entries with a placeholder). Account and Opportunity names in the dataset are unique, and the link SQL maps 150 distinct Account ids and 441 distinct Opportunity ids.
