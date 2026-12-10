# Deploying the engine agent to Choreo AI & Agent Management

`hhm_hr_agent` runs as a platform-hosted agent in [Choreo AI & Agent Management](https://console.cloud.choreolabs.com/agent-management). The platform builds it from this repository, runs it in a Development environment, and adds an API endpoint, tracing and a chat window. The RAG agent depends on a local Postgres with a pgvector index, so it stays local.

```mermaid
flowchart LR
    GH["GitHub: hhm_agents<br/>hhm_ballerina_agents/hhm_hr_agent"] -->|build| B[Ballerina build]
    B -->|deploy| D["Agent: POST /chat on 8000"]
    ENV["Environment variables<br/>BAL_CONFIG_VAR_*"] -.-> D
    D -->|get_context| E[WSO2 context engine]
    D --> M[Azure OpenAI]
    U[Try it / API key callers] --> D
```

Before you start, have these ready: the context engine's MCP URL and an API token for it, and an Azure OpenAI chat deployment (endpoint, key, deployment name, API version).

## 1. Create a project

Projects group agents. Create one for the HHM agents from **Projects → New project**.

![Create a project](assets/deploy/01-create-project.jpg)

## 2. Add a platform-hosted agent from source

Inside the project, add an agent. Choose **Platform-Hosted Agent**, so the platform builds and runs it, and **Source Code** as the source.

![Platform-hosted or externally-hosted](assets/deploy/02-add-agent.jpg)

![Source code or agent catalog](assets/deploy/03-source-type.jpg)

## 3. Point it at the code

Give the agent a name; the handle is derived from it. The source is this repository, which is public:

| Setting | Value |
| --- | --- |
| Repository | `https://github.com/gayaldassanayake/hhm_agents` |
| Branch | `main` |
| Project path | `/hhm_ballerina_agents/hhm_hr_agent` |

![Agent details](assets/deploy/04-agent-details.jpg)

![Repository details](assets/deploy/05-repository.jpg)

## 4. Build type and agent type

The package is a Ballerina program. Keep auto instrumentation on: the agent already imports `ballerinax/amp`, which is what the platform's tracing needs.

The agent serves the platform's standard chat contract (`POST /chat` on port 8000, `{message, session_id, context}` in, `{response}` out), so it is a **Chat agent**. The default TCP readiness check on 8000 fits.

You don't need to attach an LLM provider or an MCP server here. The agent brings its own Azure OpenAI model and calls the context engine itself.

![Build and agent type](assets/deploy/06-build-and-type.jpg)

## 5. Configuration

Locally the agent reads `Config.toml`. On the platform, each Ballerina configurable is set by an environment variable named `BAL_CONFIG_VAR_` followed by the configurable's name in upper case:

| Variable | What it holds | Secret |
| --- | --- | --- |
| `BAL_CONFIG_VAR_HHMCONTEXTENGINEURL` | Context engine MCP URL (ends in `/v1/mcp`) | |
| `BAL_CONFIG_VAR_HHMCONTEXTENGINETOKEN` | Context engine API token | yes |
| `BAL_CONFIG_VAR_AZUREOPENAISERVICEURL` | `https://<resource>.openai.azure.com/openai` | |
| `BAL_CONFIG_VAR_AZUREOPENAIAPIKEY` | Azure OpenAI key | yes |
| `BAL_CONFIG_VAR_AZUREOPENAIDEPLOYMENTID` | Chat deployment name | |
| `BAL_CONFIG_VAR_AZUREOPENAIAPIVERSION` | API version, for example `2025-04-01-preview` | |
| `BAL_CONFIG_VAR_AZUREOPENAIAPITYPE` | `responses` for reasoning models; leave it out otherwise | |

Mark the token and the key as secrets. The form only lets you add a new row once the previous one has a value.

![Environment variables](assets/deploy/07-environment-variables.jpg)

## 6. Build and deploy

Creating the agent starts the first build from `main`. It takes around seven minutes, mostly spent resolving Ballerina dependencies. **Build** lists each build, and its details show the stages and the log. When it completes, the platform deploys it to the Development environment.

![Builds](assets/deploy/08-build.jpg)

![Build stages and log](assets/deploy/08b-build-details.jpg)

**Deploy** shows when the environment is live, along with the agent's URL and its runtime settings: CORS on, API key authentication and tracing. Change the environment variables later under **Configurations and Secrets**, then redeploy. After pushing new code, trigger a new build and deploy it.

![Deployment](assets/deploy/09-deploy.jpg)

## 7. Try it

Ask a question in **Try it**. Simple questions come back in seconds with their sources. Questions that span many records, like the ones in [Where the context engine helps](README.md#where-the-context-engine-helps), take one to two minutes. Each run appears under **Observability → Traces**, including the `get_context` call.

![Try it](assets/deploy/10-try-it.jpg)

To call the agent from outside the console, use the invoke URL on the agent's overview page with an API key from **Security → Credentials**.
