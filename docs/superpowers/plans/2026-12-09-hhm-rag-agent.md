# HHM RAG Agent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A second HHM chat agent, `hhm_hr_rag_agent`, that answers without the context engine: Drive PDFs in an in-memory vector store plus live read-only tools for Salesforce, Postgres, SuccessFactors and Calendar, scored by the existing eval runner.

**Architecture:** New package in the existing Ballerina workspace. An `ai:Agent` on the same Azure OpenAI chat model as `hhm_hr_agent`, serving `POST /chat` on port 8001. At startup it downloads the Drive PDFs, chunks and embeds them into `ai:InMemoryVectorStore` via `ai:VectorKnowledgeBase`. Five tools: `searchDocuments`, `querySalesforce`, `queryPayments`, `queryEmployees`, `listCalendarEvents`.

**Tech Stack:** Ballerina 2201.14.1; `ballerina/ai`, `ballerinax/ai.azure` (chat + `EmbeddingProvider`), `ballerinax/salesforce`, `ballerinax/postgresql` + `postgresql.driver`, `ballerinax/googleapis.drive`, `ballerinax/googleapis.gcalendar`, `ballerina/http` (SuccessFactors OData v2); Docker `postgres:16`; Python 3 for the dataset's link script.

**Spec:** `docs/superpowers/specs/2026-12-09-hhm-rag-agent-design.md`

## Global Constraints

- Distribution `2201.14.1`, same as `hhm_hr_agent`. Never hand-edit `Dependencies.toml`; let `bal build` write it.
- Repo is public: `hhm_hr_rag_agent/Config.toml` is gitignored (root `.gitignore` already has `Config.toml`); never print or commit secrets.
- Chat contract identical to `hhm_hr_agent`: `POST /chat`, body `{session_id, message, context}`, reply `{response}`; listener timeout 300 s; on agent error reply `Sorry, I couldn't get an answer for that right now. Please try again in a moment.`
- Port `8001` (configurable `chatPort`).
- Chat model configurables and values identical to `hhm_hr_agent` (`azureOpenAiServiceUrl`, `azureOpenAiApiKey`, `azureOpenAiDeploymentId`, `azureOpenAiApiVersion`, `azureOpenAiApiType` = `responses`).
- Datasets: full-scale Salesforce/SuccessFactors/Postgres (`https://github.com/Nuvindu/sample-ai-agents/tree/main/full-scale`), Drive folder **HHM Consulting**, calendar **HHM Appointments**.
- No eval-specific content anywhere: no entity names or answers from `evals/questions.json` in prompts, tool descriptions or code.
- No explanatory code comments unless a non-obvious why. Commits authored by the user, no Claude attribution trailer.
- Do not modify `hhm_hr_agent/` or `evals/`.

## Review Focus

1. **Write attempts through the SQL/SOQL tools** (`DELETE`, `UPDATE`, `; DROP`, CTE with `INSERT`): must be refused before reaching the system. Tests in Task 2.
2. **Huge tool results** (a `SELECT *` over 500+ transactions): must be cut to a size limit with a note saying it was cut, not blow the context. Tests in Task 2.
3. **A tool's backend erroring** (bad SOQL, SuccessFactors 4xx, Postgres down): the tool returns the error text to the model so it can retry; the chat call must not fail. Test in Task 3.
4. **A Drive file that fails to parse or a non-PDF in the folder**: skip with a warning log, keep indexing the rest; startup must not die. Test in Task 4.
5. **Sessions**: two concurrent `session_id`s must not share memory (default `ai:Agent` memory handles this; verified in Task 5 smoke).

---

### Task 1: Package scaffold and local Postgres with linked ids

**Files:**
- Modify: `Ballerina.toml` (workspace `packages = ["hhm_hr_agent", "hhm_hr_rag_agent"]`)
- Create: `hhm_hr_rag_agent/Ballerina.toml` (org `gayaldassanayake`, name `hhm_hr_rag_agent`, version `0.1.0`, distribution `2201.14.1`, title `HHM RAG Agent`)
- Create: `hhm_hr_rag_agent/.gitignore` (`target/`, `Config.toml`, `trace_enabled.bal`, `_agent_chat.bal`, `postgres/data/`)
- Create: `hhm_hr_rag_agent/postgres/docker-compose.yml`
- Create: `hhm_hr_rag_agent/postgres/setup.sh`
- Create: `hhm_hr_rag_agent/README.md`
- Create: `hhm_hr_rag_agent/main.bal` (empty `public function main() {}` placeholder only if needed to build; removed in Task 5)

**Interfaces:**
- Produces: Postgres at `localhost:5433`, db `hhm`, owner user `hhm`, read-only role `hhm_reader` (SELECT on `transactions`, `consultants`) whose password is the configurable `postgresPassword`. Tables hold real Salesforce ids.

- [ ] **Step 1:** `docker-compose.yml`: service `postgres`, image `postgres:16`, port `5433:5432`, env `POSTGRES_DB=hhm`, `POSTGRES_USER=hhm`, `POSTGRES_PASSWORD` from `${HHM_PG_PASSWORD}`.
- [ ] **Step 2:** `setup.sh <dataset-repo-dir>`: `docker compose up -d`, wait for ready, load `<repo>/full-scale/postgresql/hhm_consulting.sql`, run `python3 <repo>/salesforce/load_salesforce.py --data <repo>/full-scale/salesforce --link-sql <tmp>/link.sql` (needs `SALESFORCE_BASE_URL`, `SALESFORCE_CLIENT_ID`, `SALESFORCE_CLIENT_SECRET`), print the link SQL's statement count, apply it, then create role `hhm_reader` with `HHM_PG_READER_PASSWORD` and grant SELECT only. Script exits non-zero on any failure (`set -euo pipefail`).
- [ ] **Step 3:** Run it against the dataset clone at `/private/tmp/claude-501/-Users-gayaldassanayake-Documents-context-graphs/03ab7fe4-257e-4f08-994c-9f497606b786/scratchpad/data/repo` (pull latest first). Salesforce credentials come from the user; if not provided, stop and ask.
- [ ] **Step 4: Verify linking.** Run:
  ```sql
  SELECT count(*) FROM transactions WHERE client_id ~ '^00[16]A\d+$' OR opportunity_id ~ '^006A\d+$';
  SELECT count(*) FROM consultants, unnest(client_ids) c WHERE c ~ '^001A\d+$';
  ```
  Expected: `0` and `0`. If not 0, inspect the link SQL for names that matched 0 or 2+ Accounts (story + full-scale overlap), record the findings in `README.md`, and report to the user before continuing.
- [ ] **Step 5: Verify read-only role.** As `hhm_reader`: `SELECT count(*) FROM transactions` succeeds; `DELETE FROM transactions WHERE false` fails with permission denied.
- [ ] **Step 6:** `README.md`: setup commands, required env vars and Config.toml keys (names only), how to run, how to run evals (`python3 evals/run_evals.py --url http://localhost:8001/chat`), link findings.
- [ ] **Step 7:** `bal build` in `hhm_hr_rag_agent` succeeds. Commit `Add hhm_hr_rag_agent package and local Postgres setup`.

### Task 2: Read-only guards and result trimming

**Files:**
- Create: `hhm_hr_rag_agent/guards.bal`
- Test: `hhm_hr_rag_agent/tests/guards_test.bal`

**Interfaces:**
- Produces:
  - `isolated function checkReadOnlyQuery(string query) returns error?` — accepts a single statement starting with `SELECT` or `WITH` (case-insensitive, leading whitespace/comments ignored); rejects `;` followed by more text, and any of the words `INSERT UPDATE DELETE MERGE DROP ALTER CREATE TRUNCATE GRANT REVOKE COPY CALL DO` as whole words outside string literals. Error message: `Only read-only SELECT queries are allowed.`
  - `isolated function trimResult(json result, int maxChars = 12000) returns string` — `result.toJsonString()`; if longer than `maxChars`, cut and append `\n[truncated: result was N characters; narrow the query]`.

- [ ] **Step 1: Write failing tests** in `guards_test.bal`:
  - `checkReadOnlyQuery("SELECT Name FROM Account")` is `()`; `"  with t as (select 1) select * from t"` is `()`; `"select * from transactions where method = 'card; delete'"` is `()` (keyword inside literal).
  - Error for: `"DELETE FROM transactions"`, `"SELECT 1; DROP TABLE consultants"`, `"WITH x AS (DELETE FROM transactions RETURNING *) SELECT * FROM x"`, `"UPDATE Account SET Name='x'"`.
  - `trimResult([1,2,3])` equals `"[1,2,3]"`; `trimResult(<json>[repeat("a", 20000)], 100)` has length < 200 and ends with `narrow the query]`.
- [ ] **Step 2:** `bal test` → FAIL (functions undefined).
- [ ] **Step 3:** Implement both in `guards.bal` (strip string literals with a regex before keyword scan).
- [ ] **Step 4:** `bal test` → PASS.
- [ ] **Step 5:** Commit `Add read-only query guard and result trimming`.

### Task 3: Structured-source tools

**Files:**
- Create: `hhm_hr_rag_agent/config.bal` (all configurables)
- Create: `hhm_hr_rag_agent/connections.bal` (clients)
- Create: `hhm_hr_rag_agent/tools.bal`
- Test: `hhm_hr_rag_agent/tests/tools_test.bal`

**Interfaces:**
- Consumes: `checkReadOnlyQuery`, `trimResult` (Task 2).
- Produces (all `@ai:AgentTool isolated function`, each returns `string` — errors become `"Error: <message>"` strings so the model can recover):
  - `querySalesforce(string soql) returns string` — guard, then `salesforceClient->query(soql)` collected to `record {}[]`, trimmed.
  - `queryPayments(string sql) returns string` — guard, then run it as a raw query (`sql:ParameterizedQuery q = \`\`; q.strings = [sql].cloneReadOnly();`) through `postgresClient->query(q)`, collected to `record {}[]`, trimmed. Connect as `hhm_reader` (the DB role is the real write barrier; the guard is a fast, friendly refusal).
  - `queryEmployees(string? filter = ()) returns string` — GET `https://<sfApiHost>/odata/v2/PerPerson?$format=json&$expand=personalInfoNav,emailNav&$select=personIdExternal,personalInfoNav/firstName,personalInfoNav/lastName,emailNav/emailAddress` plus `&$filter=<filter>` when given; basic auth `<sfUsername>@<sfCompanyId>` / `sfPassword`; return trimmed `d.results`.
  - `listCalendarEvents(string fromDate, string toDate, string? text = ()) returns string` — dates `YYYY-MM-DD`, UTC; `get calendars/[calendarId]/events(timeMin=from T00:00:00Z, timeMax=to T23:59:59Z, singleEvents=true, orderBy="startTime", q=text, maxResults=250)`; map each to `{summary, start, end, description, attendees: [email]}`, trimmed.
- Configurables (names fixed): `salesforceBaseUrl`, `salesforceClientId`, `salesforceClientSecret` (client-credentials grant, token URL `<baseUrl>/services/oauth2/token`); `postgresHost="localhost"`, `postgresPort=5433`, `postgresDatabase="hhm"`, `postgresUser="hhm_reader"`, `postgresPassword`; `sfApiHost`, `sfCompanyId`, `sfUsername`, `sfPassword`; `googleClientId`, `googleClientSecret`, `googleRefreshToken` (shared by Drive and Calendar; refresh URL `https://oauth2.googleapis.com/token`); `calendarId`; `driveFolderId`; `chatPort=8001`; the five Azure chat configurables from `hhm_hr_agent/config.bal`; `azureEmbeddingDeploymentId`, `azureEmbeddingApiVersion=""` (embeddings reuse the chat service URL and key).
- Tool descriptions (doc comments) name the objects/fields: Salesforce `Account(Id, Name, Industry, Type, Website, NumberOfEmployees)`, `Contact(Id, Name, Email, Title, AccountId)`, `Opportunity(Id, Name, StageName, Amount, CloseDate, AccountId, Description)`; Postgres: the two `CREATE TABLE` definitions from the dump verbatim (with their column comments); SuccessFactors: fields above, filter example `personalInfoNav/lastName eq 'X'`.

- [ ] **Step 1: Write failing tests** (`tools_test.bal`, group `live`, need Config.toml + Postgres from Task 1):
  - `queryPayments("SELECT count(*) AS n FROM transactions")` contains `"n"` and does not start with `Error`.
  - `queryPayments("DELETE FROM transactions")` starts with `Error: Only read-only`.
  - `querySalesforce("SELECT Id, Name FROM Account LIMIT 2")` contains `"Name"`.
  - `querySalesforce("SELECT Nope FROM Account")` starts with `Error:` (backend error surfaced, no panic).
  - `queryEmployees()` contains `personIdExternal`.
  - `listCalendarEvents("2026-12-01", "2026-12-01")` does not start with `Error`.
- [ ] **Step 2:** `bal test --groups live` → FAIL (undefined).
- [ ] **Step 3:** Implement `config.bal`, `connections.bal`, `tools.bal`. The user supplies credential values in `hhm_hr_rag_agent/Config.toml`; if missing, stop and ask (never print them).
- [ ] **Step 4:** `bal test --groups live` → PASS. Also `bal test --disable-groups live` still passes the unit tests.
- [ ] **Step 5:** Commit `Add read-only tools for Salesforce, Postgres, SuccessFactors and Calendar`.

### Task 4: Drive ingestion and document search

**Files:**
- Create: `hhm_hr_rag_agent/documents.bal`
- Test: `hhm_hr_rag_agent/tests/documents_test.bal`

**Interfaces:**
- Consumes: `googleClientId/Secret/RefreshToken`, `driveFolderId`, Azure embedding configurables (Task 3).
- Produces:
  - `final ai:VectorKnowledgeBase documentStore` (over `new ai:InMemoryVectorStore()` and `azure:EmbeddingProvider(azureOpenAiServiceUrl, azureOpenAiApiKey, azureEmbeddingApiVersion == "" ? () : azureEmbeddingApiVersion, azureEmbeddingDeploymentId)`).
  - `isolated function indexDriveDocuments() returns int|error` — walks `driveFolderId` recursively (`getAllFiles("'<id>' in parents and trashed = false")`, recurse into `application/vnd.google-apps.folder`), downloads each `application/pdf` via `getFileContent` to a temp file, loads with `ai:TextDataLoader`, chunks with `ai:chunkDocumentRecursively(doc, 800, 100)` (characters), sets metadata `fileName` and `folder` (path under **HHM Consulting**, e.g. `Meeting Notes/Brightline Couriers`), ingests; skips and `log:printWarn`s any file that fails or isn't a PDF; returns chunk count; logs `Indexed <files> documents as <chunks> chunks`.
  - `@ai:AgentTool isolated function searchDocuments(string query) returns string` — `documentStore.retrieve(query, 6)`; returns matches as `[n] <folder>/<fileName>\n<content>` blocks.
- Called once from module init (Task 5) via `check indexDriveDocuments()` result logged.

- [ ] **Step 1: Write failing tests** (group `live`):
  - `indexDriveDocuments()` returns `int` ≥ 13 (13 PDFs, at least one chunk each).
  - `searchDocuments("leave policy")` contains `Leave.pdf`.
  - `searchDocuments("Brightline Couriers interim findings")` contains `Brightline Couriers`.
  - Unit (no group): a helper `folderPath(string[] parents) returns string` joins names with `/` — `folderPath(["Meeting Notes", "Juniper Bakery"])` is `"Meeting Notes/Juniper Bakery"`; `folderPath([])` is `""`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement `documents.bal`.
- [ ] **Step 4:** `bal test --groups live` and `bal test --disable-groups live` → PASS.
- [ ] **Step 5:** Commit `Index Drive documents into an in-memory vector store`.

### Task 5: Agent, chat service, and eval runs

**Files:**
- Create: `hhm_hr_rag_agent/agents.bal`
- Create: `hhm_hr_rag_agent/types.bal` (same `ChatRequest`/`ChatResponse` as `hhm_hr_agent/types.bal`)
- Delete: `hhm_hr_rag_agent/main.bal` if created in Task 1
- Modify: `hhm_hr_rag_agent/README.md` (results section)

**Interfaces:**
- Consumes: all five tools, `indexDriveDocuments`, Azure chat configurables.
- Produces: `POST http://localhost:8001/chat`.

- [ ] **Step 1:** `agents.bal`: `ai:Agent hhmRagAgent` with `azure:OpenAiModelProvider` built exactly as in `hhm_hr_agent/connections.bal:31-33`; `tools = [searchDocuments, querySalesforce, queryPayments, queryEmployees, listCalendarEvents]`; module-level `int indexedChunks = check indexDriveDocuments();` so startup fails loudly if Drive is unreachable. Service: copy `hhm_hr_agent/agents.bal:29-38` with `hhmRagAgent`.
- [ ] **Step 2: System prompt** = `hhm_hr_agent`'s role and instructions, with "consulting the HHM context engine…" replaced by a generic map: client documents, meeting notes and policies → `searchDocuments`; clients, contacts and engagements → Salesforce; client payments and which consultant looks after which client → Postgres (ids link to Salesforce Account/Opportunity Ids; consultant `employee_id` is the SuccessFactors person id); employee details → SuccessFactors; appointments → Calendar. Add: "Records are as of Friday, November 27, 2026. Combine sources when a question needs it." Citation block: replace the example list with placeholders (`- Document: "<title>" (<folder>)`, `- Salesforce <object>: <name>`, `- Payment <transaction_id>`, `- Calendar event: "<title>", <date>`, `- Employee: <name> (<person id>)`).
- [ ] **Step 3: Smoke.** `bal run` in `hhm_hr_rag_agent` (Postgres up). Log shows `Indexed 13 documents as N chunks`. Then:
  ```bash
  curl -s localhost:8001/chat -H 'content-type: application/json' -d '{"session_id":"a","message":"Which consultants are in the Strategy practice? Just give me 3.","context":{}}'
  curl -s localhost:8001/chat -H 'content-type: application/json' -d '{"session_id":"a","message":"And the first one'"'"'s email?","context":{}}'
  curl -s localhost:8001/chat -H 'content-type: application/json' -d '{"session_id":"b","message":"What did I just ask you?","context":{}}'
  ```
  Expected: answers with a Sources list; the second resolves "the first one" from session `a`; session `b` has no memory of `a`.
- [ ] **Step 4: Evals.** With the agent running: `python3 evals/run_evals.py --url http://localhost:8001/chat` twice. Then with `hhm_hr_agent` running on 8000 (engine token valid): `python3 evals/run_evals.py` twice. Record in `README.md` a table: question id × (rag run 1, rag run 2, engine run 1, engine run 2) status, plus total passes and median seconds per agent.
- [ ] **Step 5:** Commit `Add HHM RAG agent chat service and first eval comparison` (results JSON stays gitignored).
