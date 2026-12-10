# HHM agents

Demo agents for the WSO2 context engine.

HHM Consulting is a fictional consulting firm. Its data lives in five systems: Salesforce (clients, opportunities), SAP SuccessFactors (employees), PostgreSQL (payments, consultants), Google Drive (PDF reports and policies) and Google Calendar (meetings). The dataset comes from [Nuvindu/sample-ai-agents](https://github.com/Nuvindu/sample-ai-agents) (`full-scale/`, `google-drive/`, `google-calendar/`).

This repo holds assistants for HHM that answer questions across those systems:

| Agent | How it reaches the data |
| --- | --- |
| [`hhm_hr_agent`](hhm_ballerina_agents/hhm_hr_agent) | HR assistant. Asks the WSO2 context engine through one MCP tool, `get_context`. Deployed to WSO2 Agent Manager. |
| [`hhm_hr_rag_agent`](hhm_ballerina_agents/hhm_hr_rag_agent) | HR assistant built without the context engine: a pgvector index of the Drive PDFs plus live read-only tools for Salesforce, PostgreSQL, SuccessFactors and Calendar. |
| [`hhm_management_agent`](hhm_management_agent) | Practice Management assistant, in Python (LangGraph). Asks the WSO2 context engine over MCP. Deployed to WSO2 Agent Manager. |

## The demo

Ask both agents the same questions, on the same Azure OpenAI model, with the same system prompt (only the sentence about where answers come from differs). One agent asks the context engine, which has already ingested the five systems. The other reaches every system itself at question time. The [evals](#evaluation) score both against the same 50 questions.

```mermaid
flowchart LR
    subgraph CE["hhm_hr_agent (port 8000)"]
        A1[Agent] -->|"get_context (MCP)"| E[WSO2 context engine]
    end
    subgraph RAG["hhm_hr_rag_agent (port 8001)"]
        A2[Agent] --> T1[Document search]
        A2 --> T2[SOQL query]
        A2 --> T3[SQL query]
        A2 --> T4[Employee query]
        A2 --> T5[Calendar listing]
    end
    SF[(Salesforce)] -. ingested .-> E
    PG[(PostgreSQL)] -. ingested .-> E
    SSF[(SAP SuccessFactors)] -. ingested .-> E
    GD[(Google Drive)] -. ingested .-> E
    GC[(Google Calendar)] -. ingested .-> E
    T1 --> VS[(pgvector index of Drive PDFs)]
    VS -. "synced on start" .-> GD
    T2 --> SF
    T3 --> PG
    T4 --> SSF
    T5 --> GC
```

One cross-system question, "Who works with Sundial Leisure Centres, and when did each join HHM?", needs Salesforce, PostgreSQL and SuccessFactors.

```mermaid
sequenceDiagram
    actor U as User
    participant A as Agent
    participant X as Context engine
    participant S as Source systems
    Note over U,S: hhm_hr_agent
    U->>A: POST /chat
    A->>X: get_context(question)
    X->>X: searches what it ingested from Salesforce, PostgreSQL, SuccessFactors
    X-->>A: statements with numbered evidence
    A-->>U: answer with a Sources list

    Note over U,S: hhm_hr_rag_agent
    U->>A: POST /chat
    A->>S: querySalesforce (SOQL): the account's Id
    A->>S: queryPayments (SQL): consultants whose client_ids include it
    A->>S: queryEmployees (OData): their start dates
    A->>A: the model joins the results
    A-->>U: answer with a Sources list
```

## Layout

Agents are grouped by language. The evals are shared, since every agent exposes the same chat contract.

```
.
├── hhm_ballerina_agents/        Ballerina workspace (Ballerina.toml)
│   ├── hhm_hr_agent/            HR assistant backed by the context engine
│   └── hhm_hr_rag_agent/        HR assistant without the context engine
│       ├── postgres/            Docker compose and setup scripts for the local Postgres
│       └── tests/               Unit tests
├── hhm_management_agent/        Practice Management assistant in Python, backed by the context engine
├── evals/
│   ├── questions.json           50 questions with expected answers
│   ├── run_evals.py             Asks each question and grades the answer
│   └── results/                 Saved answers (gitignored)
└── docs/superpowers/
    ├── specs/                   Design of the RAG agent
    └── plans/                   Implementation plan of the RAG agent
```

| Path | What it is |
| --- | --- |
| `hhm_hr_agent/agents.bal` | System prompt, agent, and the `POST /chat` service |
| `hhm_hr_agent/connections.bal` | MCP toolkit for the context engine and the Azure OpenAI model |
| `hhm_hr_rag_agent/tools.bal` | Read-only tools: Salesforce, Postgres, SuccessFactors, Calendar |
| `hhm_hr_rag_agent/documents.bal` | Drive PDF sync and retrieval over pgvector |
| `hhm_hr_rag_agent/guards.bal` | Guards that keep the tools read-only |
| `hhm_hr_rag_agent/README.md` | Setup, Postgres and vector store details |

Design: [spec](docs/superpowers/specs/2026-12-09-hhm-rag-agent-design.md), [plan](docs/superpowers/plans/2026-12-09-hhm-rag-agent.md).

## Running

Prerequisites:

- Ballerina distribution 2201.14.x and a matching Java runtime
- Docker, for the RAG agent's Postgres (pgvector image)
- Python 3, for the evals (standard library only)
- Access to the data sources, an Azure OpenAI chat deployment, and for the engine agent a context engine MCP endpoint

Each package reads a `Config.toml` in its own directory. It is gitignored. Keys:

| Package | Keys |
| --- | --- |
| `hhm_hr_agent` | `hhmContextEngineUrl`, `hhmContextEngineToken`, `azureOpenAiServiceUrl`, `azureOpenAiApiKey`, `azureOpenAiDeploymentId`, `azureOpenAiApiVersion`, `azureOpenAiApiType`, `chatPort` |
| `hhm_hr_rag_agent` | The Azure OpenAI keys above, plus `azureEmbeddingDeploymentId`, `azureEmbeddingApiVersion`, `salesforceBaseUrl`, `salesforceClientId`, `salesforceClientSecret`, `postgresHost`, `postgresPort`, `postgresDatabase`, `postgresUser`, `postgresPassword`, `vectorStoreUser`, `vectorStorePassword`, `sfApiHost`, `sfCompanyId`, `sfUsername`, `sfPassword`, `googleCalendarClientId`, `googleCalendarClientSecret`, `googleCalendarRefreshToken`, `calendarId`, `googleDriveClientId`, `googleDriveClientSecret`, `googleDriveRefreshToken`, `driveFolderId`, `chatPort` |

Set up the RAG agent's Postgres first by following [its README](hhm_ballerina_agents/hhm_hr_rag_agent/README.md). Then run each agent from its package directory:

| Agent | Command | Endpoint |
| --- | --- | --- |
| Engine agent | `cd hhm_ballerina_agents/hhm_hr_agent && bal run` | `POST http://localhost:8000/chat` |
| RAG agent | `cd hhm_ballerina_agents/hhm_hr_rag_agent && bal run` | `POST http://localhost:8001/chat` |

The Practice Management agent is configured with environment variables instead of a `Config.toml`. It also serves on port 8000, so set `AGENT_PORT` to run it next to the engine agent. See [its README](hhm_management_agent/README.md) for the variables, how to run it locally and how to deploy it to Agent Manager.

The chat contract is the same for all of them. The request is `{"session_id": "...", "message": "...", "context": {}}` and the reply carries `response`. The RAG agent syncs the Drive PDFs into pgvector before it starts serving.

```
curl -s localhost:8000/chat -H 'Content-Type: application/json' \
  -d '{"session_id":"demo-1","message":"How much has Turnstone Hotels paid HHM, and for what?","context":{}}'
```

## Evaluation

`evals/questions.json` has 50 questions. They were written only from the dataset by someone who had not seen either agent, so neither agent shaped them. Each has the sources it needs (some span two or three systems), a reference answer, and `mustContain` strings. Some questions have no answer in the data, and the agent should say so.

`evals/run_evals.py` sends each question to `POST /chat` with a fresh session and grades by substring. An answer passes if it contains every `mustContain` string, or, for questions with no answer, if it says the information is not available. Day-month dates are normalised before matching.

```
python3 evals/run_evals.py                                       # engine agent, port 8000
python3 evals/run_evals.py --url http://localhost:8001/chat      # RAG agent
python3 evals/run_evals.py --only cross,cal-01 --parallel 5      # subset, 5 at a time
```

| Option | Meaning |
| --- | --- |
| `--url` | Chat endpoint (default `http://localhost:8000/chat`) |
| `--only` | Comma-separated question ids or id prefixes |
| `--parallel` | Concurrent requests (default 3) |
| `--timeout` | Seconds per question (default 300) |
| `--questions` | Alternative questions file |

Per-question answers are written to `evals/results/<timestamp>.json` (gitignored). The script exits non-zero if any question does not pass.
