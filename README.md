# HHM agents

Demo agents for the WSO2 context engine.

HHM Consulting is a fictional consulting firm. Its data lives in five systems: Salesforce (clients, opportunities), SAP SuccessFactors (employees), PostgreSQL (payments, consultants), Google Drive (PDF reports and policies) and Google Calendar (meetings). The dataset comes from [Nuvindu/sample-ai-agents](https://github.com/Nuvindu/sample-ai-agents) (`full-scale/`, `google-drive/`, `google-calendar/`).

This repo holds assistants for HHM that answer questions across those systems:

| Agent | How it reaches the data |
| --- | --- |
| [`hhm_hr_agent`](hhm_ballerina_agents/hhm_hr_agent) | HR assistant. Asks the WSO2 context engine through one MCP tool, `get_context`. Deployed to WSO2 Agent Manager ([guide](#deploying-to-choreo-ai--agent-management)). |
| [`hhm_hr_rag_agent`](hhm_ballerina_agents/hhm_hr_rag_agent) | HR assistant built without the context engine: a pgvector index of the Drive PDFs plus live read-only tools for Salesforce, PostgreSQL, SuccessFactors and Calendar. |
| [`hhm_management_agent`](hhm_management_agent) | Practice Management assistant, in Python (LangGraph). Asks the WSO2 context engine over MCP. Deployed to WSO2 Agent Manager. |

## The demo

Ask both agents the same questions, on the same Azure OpenAI model, with the same system prompt (only the sentence about where answers come from differs). One agent asks the context engine, which has already ingested the five systems. The other reaches every system itself at question time. [Where the context engine helps](#where-the-context-engine-helps) walks through two questions where it makes the difference.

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

Agents are grouped by language, and every agent exposes the same chat contract.

```
.
├── hhm_ballerina_agents/        Ballerina workspace (Ballerina.toml)
│   ├── hhm_hr_agent/            HR assistant backed by the context engine
│   └── hhm_hr_rag_agent/        HR assistant without the context engine
│       ├── postgres/            Docker compose and setup scripts for the local Postgres
│       └── tests/               Unit tests
├── hhm_management_agent/        Practice Management assistant in Python, backed by the context engine
└── assets/                      Diagrams and deployment screenshots used in this README
```

| Path | What it is |
| --- | --- |
| `hhm_hr_agent/agents.bal` | System prompt, agent, and the `POST /chat` service |
| `hhm_hr_agent/connections.bal` | MCP toolkit for the context engine and the Azure OpenAI model |
| `hhm_hr_rag_agent/tools.bal` | Read-only tools: Salesforce, Postgres, SuccessFactors, Calendar |
| `hhm_hr_rag_agent/documents.bal` | Drive PDF sync and retrieval over pgvector |
| `hhm_hr_rag_agent/guards.bal` | Guards that keep the tools read-only |
| `hhm_hr_rag_agent/README.md` | Setup, Postgres and vector store details |

## Running

Prerequisites:

- Ballerina distribution 2201.14.x and a matching Java runtime
- Docker, for the RAG agent's Postgres (pgvector image)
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

## Deploying to Choreo AI & Agent Management

The engine agent, `hhm_hr_agent`, runs as a platform-hosted agent in [Choreo AI & Agent Management](https://console.cloud.choreolabs.com/agent-management). The platform builds it from this repository, runs it, and adds an API endpoint, tracing and a chat window to try it. The RAG agent needs the local Postgres and pgvector index, so it is meant to run locally.

```mermaid
flowchart LR
    GH["GitHub: hhm_agents<br/>hhm_ballerina_agents/hhm_hr_agent"] -->|build| B[Ballerina build]
    B -->|deploy| D["Agent: POST /chat on 8000"]
    ENV["Environment variables<br/>BAL_CONFIG_VAR_*"] -.-> D
    D -->|get_context| E[WSO2 context engine]
    D --> M[Azure OpenAI]
    U[Try it / API key callers] --> D
```

### 1. Create a project

**Projects → New project**. Name it (for example `HHM Agents`); the project ID is filled in from the name.

![Create a Project form](assets/deploy/01-create-project.jpg)

### 2. Add a platform-hosted agent from source code

In the project, choose **Add Agent or AI Service**, then **Platform-Hosted Agent → Deploy a new agent**, then **Source Code → Use source code**.

![Add a New Agent: externally-hosted or platform-hosted](assets/deploy/02-add-agent.jpg)

![Pick a source type: Source Code](assets/deploy/03-source-type.jpg)

### 3. Fill in the agent and repository details

| Field | Value |
| --- | --- |
| Name | `HHM HR Agent` (the handle becomes `hhm-hr-agent`) |
| Description | optional |
| Repository visibility | Public repository |
| GitHub repository | `https://github.com/gayaldassanayake/hhm_agents` |
| Branch | `main` |
| Project path | `/hhm_ballerina_agents/hhm_hr_agent` |

![Agent details](assets/deploy/04-agent-details.jpg)

![Repository details](assets/deploy/05-repository.jpg)

### 4. Choose the build and the agent type

- **Build details:** Ballerina, with **Auto instrumentation** on. The agent already has the `import ballerinax/amp as _;` the platform needs for tracing.
- **Agent type:** Chat agent. It is the same contract the agent serves: `POST /chat` on port 8000, request `{message, session_id, context}`, reply `{response}`.
- Leave the readiness check (TCP on 8000), LLM providers and MCP servers as they are. The agent brings its own Azure OpenAI model and calls the context engine itself.

![Ballerina build and Chat agent type](assets/deploy/06-build-and-type.jpg)

### 5. Add the configuration as environment variables

The agent reads Ballerina configurables, not a `Config.toml`, when it runs on the platform. Each configurable `name` becomes the variable `BAL_CONFIG_VAR_<NAME IN UPPERCASE>`. Under **Environment Variables → Add variable**, add:

| Key | Value | Secret |
| --- | --- | --- |
| `BAL_CONFIG_VAR_HHMCONTEXTENGINEURL` | context engine MCP URL, ending in `/v1/mcp` | |
| `BAL_CONFIG_VAR_HHMCONTEXTENGINETOKEN` | context engine API token | yes |
| `BAL_CONFIG_VAR_AZUREOPENAISERVICEURL` | `https://<resource>.openai.azure.com/openai` | |
| `BAL_CONFIG_VAR_AZUREOPENAIAPIKEY` | Azure OpenAI key | yes |
| `BAL_CONFIG_VAR_AZUREOPENAIDEPLOYMENTID` | chat deployment name | |
| `BAL_CONFIG_VAR_AZUREOPENAIAPIVERSION` | for example `2025-04-01-preview` | |
| `BAL_CONFIG_VAR_AZUREOPENAIAPITYPE` | `responses` for reasoning models, otherwise leave it out | |

Tick **Mark as Secret** for the token and the key. A new row can only be added once the previous row has a value.

![Environment variables](assets/deploy/07-environment-variables.jpg)

### 6. Create and deploy

Click **Create and deploy**. The platform builds the package from `main` and deploys it to the Development environment.

- **Build** lists each build with its branch and commit. Wait for **Completed**. After pushing new code, use **Trigger a Build** here, then deploy the new build.

![Build page](assets/deploy/08-build.jpg)

**Details** on a build shows its stages (Initiated, Triggered, Build execution, Build workflow, Workload update) and the build log. The first build takes about seven minutes, most of it resolving Ballerina dependencies.

![Build details](assets/deploy/08b-build-details.jpg)

- **Deploy** shows the environment. Once **Deployment Status** reads **Deployed**, the agent is live. **Configurations and Secrets → Configure** is where you change the environment variables later (redeploy afterwards), and it shows the defaults the platform applies: CORS on, API key authentication, tracing on.

![Deploy page](assets/deploy/09-deploy.jpg)

### 7. Try it in the console

Open **Try it** and ask a question. A simple one such as *How many days of annual leave do HHM employees get?* comes back in a few seconds with its source (the Leave policy). Questions that span many records, like the one in [Example 1](#example-1-an-answer-spread-over-many-look-alike-documents), take one to two minutes. Each run then shows up under **Observability → Traces**, including the `get_context` call.

![Try it](assets/deploy/10-try-it.jpg)

The agent **Overview** shows the invoke URL of the `POST /chat` endpoint. Callers outside the console need an API key, which you create under **Security → Credentials**.

## Where the context engine helps

For most single-record questions the two agents give the same answer. The gap shows when the answer is spread across many similar documents, or when it depends on who did what in a document rather than on what the document is about. Both examples below use only Google Drive. Neither answer is held in Postgres, Salesforce or the calendar, so the RAG agent's other tools can't help.

### How each agent reads Drive

```mermaid
sequenceDiagram
    actor U as User
    participant R as RAG agent
    participant V as pgvector (965 chunks)
    participant C as Context engine agent
    participant E as Context engine

    Note over V: At startup: each PDF is cut into 800-character chunks and embedded
    U->>R: question
    R->>V: searchDocuments(query)
    V-->>R: the 6 chunks whose embeddings are closest to the query
    R-->>U: answer from those 6 chunks

    Note over E: At ingestion: facts are extracted from every record as<br/>subject → relation → object, linked to the record they came from
    U->>C: question
    C->>E: get_context(question)
    E->>E: finds the matching facts and follows links between records
    E-->>C: answer + numbered statements + evidence
    C-->>U: answer with sources
```

The RAG agent sees whatever ranks in the top 6 for its query and nothing else. If an answer needs more passages than that, or the right passage ranks lower, the answer comes back incomplete, and nothing in the results tells the agent anything is missing. The context engine has already turned each document into facts, so a question like "which X have date Y" becomes a lookup over those facts instead of a similarity ranking over text.

### Example 1: an answer spread over many look-alike documents

> Which engagements have their final presentation on December 21, 2026?

The correct answer is six engagements: Burdock Garden Centres, Jasper Hardware, Lantern Home Stores, Mainsail Inns, Moorhen Solar and Vetch Builders. Each date is in the engagement's statement of work and again in its interim findings report.

![Example 1: the RAG agent's top 6 passages include three statements of work with other dates; the context engine returns a "scheduled on 2026-12-21" fact for each of the six engagements](assets/example-1-final-presentations.svg)

- **RAG agent:** lists two or three engagements and presents them as the full list. The search ranks passages by topic, and every statement of work is written from the same template, so the Foxtail, Pennyroyal and Millrace statements of work (final presentations on December 23, January 4 and January 5) rank alongside the correct ones and take up half the slots.
- **Context engine agent:** lists all six, each backed by its statement of work.

### Example 2: a person mentioned once, and someone else with the same first name

> Which interim findings reports did Xavier Vance review?

The correct answer is two reports: Foxtail Metalworks supply chain review (prepared by Rosalind Zeller) and Quill Removals procurement review (prepared by Cormac Park).

![Example 2: the RAG agent's top 6 passages are dominated by Capstan Grocers documents written by Xavier Pham and Quill Removals meeting notes; the context engine returns "Xavier Vance reviewed" facts for both reports](assets/example-2-reviewer.svg)

- **RAG agent:** sometimes finds only Quill Removals. "Reviewed by Xavier Vance" is a single line at the top of each report. Meanwhile Xavier Pham, a different person, prepared the Capstan Grocers report and wrote its meeting notes, and those passages outrank the Foxtail report. Whether Foxtail makes the top 6 depends on how the agent words its search.
- **Context engine agent:** returns `Xavier Vance → reviewed → …` for both reports, along with who prepared each one, every time.

### Try it

Run both agents (see [Running](#running)) and ask each the same question:

```
for port in 8000 8001; do
  curl -s localhost:$port/chat -H 'Content-Type: application/json' \
    -d '{"session_id":"demo-'$port'","message":"Which engagements have their final presentation on December 21, 2026?","context":{}}' \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["response"])'
done
```

The RAG passages in the diagrams come from running the search with the question text. The agent writes its own search query, so its 6 passages can differ slightly from run to run.
