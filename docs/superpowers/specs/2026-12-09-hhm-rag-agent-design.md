# HHM agent without the context engine: design

Date: 2026-12-09

## Why

`hhm_hr_agent` answers HHM Consulting questions through the context engine (one MCP tool, `get_context`). We want to know whether the engine beats what a developer would build without it. This design is that second agent: same questions, same model, but it reads the source systems itself, with an in-memory vector store for documents. Both agents are scored with the same eval set and runner. There is no preferred winner; the goal is an honest comparison.

## Goals

- A second chat agent, `hhm_hr_rag_agent`, that answers the same kinds of questions as `hhm_hr_agent` without the context engine.
- Built to the bar of "a competent developer, a day or two, Ballerina's standard pieces". Not tuned to the 18 eval questions.
- Scored by the existing `evals/run_evals.py` and `evals/questions.json`, unchanged except for `--url`.

## Non-goals

- Cloud or Agent Manager deployment, tracing, gateway auth. Local runs only.
- Freshness beyond start-up. Decided 2026-12-10: the Drive PDFs are indexed into pgvector in the local Postgres (schema `rag`) and synced against Drive on every start (new, changed and removed files); there is no re-sync while the agent runs.
- Changes to `hhm_hr_agent`.

## Anti-goals (a failure even if it works)

- Hand-tuning to the eval set: question-specific tools, prompts that mention eval answers or entities, few-shot examples copied from `questions.json`.
- Handicapping it: deliberately weak prompts, tiny retrieval, or tools that cannot reach data the engine could reach.
- Using a different chat model or settings from `hhm_hr_agent`, which would confound the comparison.

## Data (what the engine was given)

From https://github.com/Nuvindu/sample-ai-agents:

| Source | Dataset | Holds | How this agent reads it |
| --- | --- | --- | --- |
| Salesforce | `full-scale/salesforce` (already loaded in the live org; the org also holds the smaller story set, same as for the engine) | Accounts (clients), Contacts, Opportunities (engagements) | Live, through the `ballerinax/salesforce` connector |
| SAP SuccessFactors | `full-scale/successfactors` (live tenant) | Employees (`PerPerson`, `PerPersonal`, `PerEmail`) | Live, OData v2 over `ballerina/http` |
| PostgreSQL | `full-scale/postgresql/hhm_consulting.sql` | `transactions` (client payments), `consultants` | Local Docker `postgres:16` loaded with that dump, through `ballerinax/postgresql` |
| Google Drive | `google-drive/` (13 PDFs in the **HHM Consulting** folder: `Client Documents`, `Meeting Notes/<client>`, `Policies`) | Proposals, statements of work, findings, meeting notes, policies | Downloaded through `ballerinax/googleapis.drive` at startup, embedded into the vector store |
| Google Calendar | `google-calendar/hhm-appointments.ics` (the **HHM Appointments** calendar) | Appointments, with consultant and client in the description | Live, through `ballerinax/googleapis.gcalendar` |

The user has working connection credentials for Salesforce, SuccessFactors, Drive and Calendar. Postgres is new and local.

## How it works

```
POST /chat ─▶ hhm_hr_rag_agent (ai:Agent, Azure OpenAI chat model, same as hhm_hr_agent)
                 ├─ searchDocuments(query)          ─▶ in-memory vector store (Drive PDFs, embedded at startup)
                 ├─ querySalesforce(soql)           ─▶ Salesforce (read-only SOQL)
                 ├─ queryPayments(sql)              ─▶ local Postgres (read-only SQL)
                 ├─ queryEmployees(filter)          ─▶ SuccessFactors OData
                 └─ listCalendarEvents(from, to, q) ─▶ Google Calendar
```

### Project layout

- New package `hhm_hr_rag_agent/` in the existing Ballerina workspace (add it to `packages` in the root `Ballerina.toml`), same distribution as `hhm_hr_agent` (2201.14.1).
- Own gitignored `Config.toml`. Secrets never committed (the repo is public).
- `docker-compose.yml` (or a short script) under `hhm_hr_rag_agent/` that starts `postgres:16` and loads the full-scale dump. Setup steps in a short README in that package.

### Postgres ID linking

The full-scale dump ships placeholder Salesforce ids (`001A01`, `006A01` onwards) in `transactions.client_id`, `transactions.opportunity_id` and `consultants.client_ids`, and the rows hold no client names. Loaded as is, nothing in Postgres can be joined to Salesforce, by the agent or anyone. So setup runs the dataset's own documented step, as was done for the engine: `salesforce/load_salesforce.py --link-sql <file>` pointed at the `full-scale/` files, which looks up the real Account and Opportunity ids in the live org and writes SQL that swaps them in; apply it after loading the dump.

The org holds both the story and full-scale sets, and they share some names. Before applying the SQL, check it for placeholders that matched more than one record or none, and record what was found in the package README. This is data preparation only; the agent itself works out every join at runtime through its tools.

### Chat contract

Same as `hhm_hr_agent`, so the eval runner works unchanged: `POST /chat` with `{session_id, message, context}`, reply `{response}`. Default port 8001 so both agents can run at once. Listener timeout 300 s. Same friendly error reply on agent failure (the runner treats `Sorry, I couldn't get an answer` as ERROR). Per-session memory as in `hhm_hr_agent` (default short-term memory).

### Model and embeddings

- Chat: `ballerinax/ai.azure` `OpenAiModelProvider`, same configurables and values as `hhm_hr_agent` (service URL, key, deployment, API version, `apiType = responses`).
- Embeddings: `ballerinax/ai.azure` `EmbeddingProvider` with the user's `text-embedding-3-small` deployment on the same Azure resource.

### Documents (vector store)

- At startup: list the **HHM Consulting** folder tree in Drive, download each PDF to a temp directory, load with `ai:TextDataLoader`, chunk with the `ai` module's recursive chunker, embed, and store in `ai:InMemoryVectorStore` through `ai:VectorKnowledgeBase`.
- Each chunk keeps metadata: file name and folder path (e.g. `Meeting Notes/Brightline Couriers`), so answers can cite the document.
- Tool `searchDocuments(query)` returns the top matches (default around 5–8) with their file names.
- Chunk size, overlap and top-k: builder's call, using sensible defaults (not tuned against the eval set).

### Structured sources (live tools)

General-purpose, read-only tools, not one tool per question:

- `querySalesforce(soql)`: runs a SOQL query. Reject anything that is not a `SELECT`. Description lists the objects and the useful fields (Account, Contact, Opportunity).
- `queryPayments(sql)`: runs SQL on local Postgres as a read-only user (or in a read-only transaction). Description includes the `transactions` and `consultants` table definitions from the dump.
- `queryEmployees(filter)`: queries SuccessFactors OData (`PerPerson` with `PerPersonal` and `PerEmail` expanded, or the equivalent the tenant supports), with an optional OData `$filter`. Description names the useful fields.
- `listCalendarEvents(from, to, text?)`: events in a date range on the **HHM Appointments** calendar, optional free-text filter.

Results are trimmed to a sensible size so one tool call cannot overflow the context.

### System prompt

The same prompt as `hhm_hr_agent`, line for line, with only the context-engine wording replaced by "HHM's systems through the available tools" and the same citation examples. No map of which system holds what, no hints on how ids link across systems, no as-of date: the tool descriptions and the dataset's own schema comments are the only guidance (decided 2026-12-10 for a fair comparison). Nothing specific to eval questions.

## Evaluation

1. Start Postgres, then `hhm_hr_rag_agent` (it indexes Drive at startup and logs how many chunks it stored).
2. `python3 evals/run_evals.py --url http://localhost:8001/chat`.
3. Run each agent twice and compare pass counts and seconds per question (what the runner already records). No token or tool-call logging for now (call made in design; easy to add later).
4. Compare with `hhm_hr_agent` runs from the same day. Note that eval grading is substring-based, and the answer-quality notes from earlier runs (for example SuccessFactors gaps in the engine) apply.

## Decided

- Approach: Drive documents in an in-memory vector store; Salesforce, SuccessFactors, Postgres and Calendar read live through general-purpose tools. (Discussed: putting everything in the vector store is weak for exact lookups, filters, counts and "not found"; indexing both ways duplicates facts.)
- Full-scale datasets for Salesforce, SuccessFactors and Postgres; Drive and Calendar as loaded for the engine.
- Postgres runs locally in Docker.
- Drive files are read through the Drive API, not the local dataset clone.
- Embeddings: Azure `text-embedding-3-small`.
- Same Ballerina workspace, separate package; local only.
- Postgres placeholder ids are linked with the dataset's own `--link-sql` step; the agent figures out joins itself at runtime.

## Calls made in design (check these)

- Port 8001, same chat contract and error reply as `hhm_hr_agent`.
- Generic SQL/SOQL/OData/calendar tools rather than narrow ones; Drive read through the API at startup.
- System prompt mirrors `hhm_hr_agent`'s (2026-12-10; earlier it added a source map and the as-of date).
- Metrics: pass count and seconds, two runs per agent; no token logging.

## Left to the builder

- Exact connector versions, config names and auth shapes (OAuth refresh tokens for Salesforce/Google, basic or OAuth for SuccessFactors, matching the user's credentials).
- Chunking parameters, top-k, result trimming limits.
- Whether the read-only guard for SQL is a DB role, a read-only transaction or both.
- Port and file names, within the conventions above.
