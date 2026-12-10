# HHM HR RAG Agent

Answers questions from the source systems directly, with no context engine. A Ballerina AI agent (Azure OpenAI) serves `POST /chat` on `chatPort` and calls read-only tools: SOQL against Salesforce, SQL against the local Postgres payments database, OData against SAP SuccessFactors, Google Calendar event listing, and retrieval over the Google Drive PDFs, indexed into pgvector in the same Postgres and synced with Drive at startup. It is a baseline for comparing against the context engine, so the tools only expose what the source systems themselves hold.

## Configuration

`Config.toml` keys (names only):

| Group | Keys |
| --- | --- |
| Azure OpenAI chat | `azureOpenAiServiceUrl`, `azureOpenAiApiKey`, `azureOpenAiDeploymentId`, `azureOpenAiApiVersion`, `azureOpenAiApiType` (`"responses"` for reasoning models, as in `hhm_hr_agent`) |
| Azure OpenAI embeddings | `azureEmbeddingDeploymentId`, `azureEmbeddingApiVersion` |
| Postgres | `postgresHost`, `postgresPort`, `postgresDatabase`, `postgresUser`, `postgresPassword` |
| Vector store (role `hhm_indexer`, schema `rag`) | `vectorStoreUser` (default `hhm_indexer`), `vectorStorePassword` |
| Salesforce | `salesforceBaseUrl`, `salesforceClientId`, `salesforceClientSecret` |
| SAP SuccessFactors | `sfApiHost`, `sfCompanyId`, `sfUsername`, `sfPassword` |
| Google Calendar | `googleCalendarClientId`, `googleCalendarClientSecret`, `googleCalendarRefreshToken`, `calendarId` (optional; empty searches every calendar on the account) |
| Google Drive | `googleDriveClientId`, `googleDriveClientSecret`, `googleDriveRefreshToken`, `driveFolderId` |
| Service | `chatPort` |

Every test, including the ungrouped ones, needs a full `Config.toml` and the local Postgres running, because the clients are initialised at module load.


## Local Postgres

Postgres 16 (the `pgvector/pgvector:pg16` image) runs in Docker, bound to `127.0.0.1:5434` (database `hhm`, owner `hhm`) and holds the full-scale HHM `transactions` and `consultants` tables with real Salesforce ids. A read-only role `hhm_reader` has SELECT on those two tables only and cannot see schema `rag`.

```
git clone https://github.com/Nuvindu/sample-ai-agents <dataset-repo-dir>
./postgres/setup.sh <dataset-repo-dir>
```

The script reads the Salesforce settings and the reader password from `Config.toml`, starts the container, loads `full-scale/postgresql/hhm_consulting.sql`, applies the id link SQL and creates the reader role, then runs `postgres/setup_vectors.sh`. It runs the dataset loader with `--dry-run --link-sql`, so it only reads from Salesforce and fails if the full-scale dataset is not already in the org. Before loading, `postgres/check_org_duplicates.py` queries the org (read-only) for Accounts or Opportunities that share a name; the script prints the counts and exits non-zero if any exist, since the link SQL would then be ambiguous. The loader is run with the system CA bundle (`SSL_CERT_FILE=/etc/ssl/cert.pem` when unset).

Settings (environment overrides `Config.toml`):

| Purpose | Environment variable | Config.toml key |
| --- | --- | --- |
| Salesforce org URL | `SALESFORCE_BASE_URL` | `salesforceBaseUrl` |
| Salesforce client id | `SALESFORCE_CLIENT_ID` | `salesforceClientId` |
| Salesforce client secret | `SALESFORCE_CLIENT_SECRET` | `salesforceClientSecret` |
| `hhm_reader` password | `HHM_PG_READER_PASSWORD` | `postgresPassword` |
| `hhm_indexer` password | `HHM_PG_INDEXER_PASSWORD` | `vectorStorePassword` |
| `hhm` owner password (random if unset; the script uses the container socket) | `HHM_PG_PASSWORD` | |

### Vector store

`postgres/setup_vectors.sh` is idempotent and also runs at the end of `setup.sh`. To add it to an existing database, generate a password, put it in `Config.toml` as `vectorStorePassword`, switch the container to the pgvector image (`docker compose up -d` in `postgres/`, which keeps the volume) and run `./postgres/setup_vectors.sh`. It enables the `vector` extension, creates the `hhm_indexer` login role (search path `rag, public`) and the schema `rag` owned by it, and revokes access to `rag` from everyone else. The agent creates `rag.vector_store` (1536 dimensions, `text-embedding-3-small`) and `rag.indexed_files` itself on first start.

To force a full re-index, drop the schema content: `docker compose exec postgres psql -U hhm -d hhm -c 'DROP SCHEMA rag CASCADE'`, then run `./postgres/setup_vectors.sh` to recreate it.

To reset and re-run setup: `HHM_PG_PASSWORD=<password> docker compose down -v` in `postgres/`, then `./postgres/setup.sh` again.

## Run

```
bal run
```

Syncs the Drive PDFs into the vector store, then serves `POST http://localhost:8001/chat`. On each start the agent lists the PDFs in the Drive folder tree and compares them with `rag.indexed_files`: new files are indexed, files whose modified time, name or folder changed are re-indexed, files gone from Drive are removed, and the rest are skipped. A file is recorded only after its chunks are stored, so a PDF that fails is skipped with a warning and retried on the next start. Up to 4 PDFs are indexed concurrently, each embedded in one batch. The log ends the sync with `Synced documents: N added, N updated, N removed, N unchanged, N failed (M chunks total)`. If Drive cannot be listed, the agent serves the existing index with a warning; with an empty index it fails to start. Needs the Drive settings in `Config.toml` and the vector store setup above.

## Evals

```
python3 evals/run_evals.py --url http://localhost:8001/chat
```

## Id linking findings

The link SQL had 741 statements: 150 Account id swaps in `transactions`, 150 in `consultants.client_ids`, and 441 Opportunity id swaps. After applying it, no placeholder ids remain (0 rows in `transactions` with a placeholder client or opportunity id, 0 `consultants.client_ids` entries with a placeholder). Org check (`postgres/check_org_duplicates.py`): the org holds exactly 150 Accounts matching the dataset's 150 names, with 0 duplicate Account names, 0 duplicate Opportunity names within an Account, and 441 Opportunities with 441 distinct names (0 collisions across Accounts). The link SQL is therefore unambiguous.

## Results (2026-12-09 and 2026-12-10)

Two runs of `evals/run_evals.py` per agent, same Azure chat model. The RAG agent indexed 113 Drive documents as 965 chunks at startup (about 12 minutes; one document skipped because its embedding failed). Its calendar was not configured: the Google account behind the configured token does not hold the HHM appointments, so the `cal-*` questions could not be answered by it.

RAG 3 and 4 (2026-12-10) ran after the calendar was configured, with the calendar tool searching every calendar on the account and HTTP retries on the Drive and embedding clients. The network was unstable that day: indexing took about 1 h 52 min, three documents were skipped after failed embeddings (110 documents, 922 chunks), and every ERROR in those runs is a dropped connection to the Azure chat model (`hhm_hr_agent` has the same model client, with no retries).

| Question | RAG 1 | RAG 2 | RAG 3 | RAG 4 | Engine 1 | Engine 2 |
|---|---|---|---|---|---|---|
| readme-01 | FAIL | FAIL | ERROR | ERROR | FAIL | FAIL |
| readme-02 | PASS | PASS | ERROR | ERROR | PASS | PASS |
| readme-03 | PASS | PASS | PASS | ERROR | FAIL | FAIL |
| readme-04 | PASS | PASS | PASS | PASS | FAIL | FAIL |
| sf-01 | PASS | PASS | PASS | PASS | PASS | PASS |
| sf-02 | PASS | PASS | PASS | PASS | PASS | PASS |
| pg-01 | PASS | PASS | PASS | PASS | PASS | ERROR |
| people-01 | PASS | FAIL | PASS | PASS | FAIL | FAIL |
| drive-01 | PASS | PASS | PASS | PASS | PASS | PASS |
| drive-02 | PASS | PASS | PASS | PASS | FAIL | FAIL |
| drive-03 | PASS | PASS | PASS | PASS | FAIL | ERROR |
| drive-04 | PASS | PASS | PASS | PASS | FAIL | ERROR |
| cal-01 | no calendar | no calendar | PASS | FAIL | PASS | ERROR |
| cal-02 | no calendar | no calendar | PASS | PASS | PASS | ERROR |
| cal-03 | no calendar | no calendar | PASS | PASS | PASS | PASS |
| cross-01 | PASS | FAIL | FAIL | PASS | FAIL | FAIL |
| none-01 | FAIL | FAIL | FAIL | FAIL | FAIL | FAIL |
| none-02 | FAIL | FAIL | FAIL | FAIL | FAIL | FAIL |
| **Passed** | **12/18** | **10/18** | **13/18** | **12/18** | **8/18** | **5/18** |

Median seconds per question: RAG 7.9 (runs 1-2), 7.9 and 6.8 (runs 3-4); engine 79.2.

Notes:
- `none-01` fails for both agents although both answered "I couldn’t find…": the runner's no-answer pattern only matches a straight apostrophe, not `’`.
- `none-02` expects no answer, but the Leave policy in Drive does state the sick-leave allowance; the question needs review.
- `cal-01` (RAG 4) and `cross-01` (RAG 3) are correct answers that write the date as "1 December" and "3 June"; the runner only accepts "December 1" and "June 3".
- `readme-01`, `people-01` and `cross-01` (RAG 1-2): the employee tool returns the correct start dates, but the model sometimes doubts that `startDate` is the hire date and declines to state it.
