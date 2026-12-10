from __future__ import annotations

import asyncio
import logging
import uuid
from contextlib import asynccontextmanager
from typing import Any

from fastapi import FastAPI, HTTPException
from langchain_core.messages import AIMessage, HumanMessage
from pydantic import BaseModel

from agent import build_agent, describe_error, load_engine_tools, reply_text
from config import Config

logging.basicConfig(level=logging.INFO)
log = logging.getLogger("practice-management")

CONFIG = Config.from_env()

# Built once the engine has listed its tools. An engine that can't be reached
# at startup is tried again on the next chat, rather than crash-looping the pod.
AGENT: Any = None
ENGINE_TOOLS: list[str] = []
ENGINE_ERROR: str | None = None
_connecting = asyncio.Lock()


async def connect() -> Any:
    global AGENT, ENGINE_TOOLS, ENGINE_ERROR
    async with _connecting:
        if AGENT is None:
            try:
                tools = await load_engine_tools(CONFIG)
            except Exception as exc:  # noqa: BLE001
                ENGINE_ERROR = describe_error(exc)
                log.warning("Can't load the context engine's tools from %s: %s", CONFIG.engine_url, ENGINE_ERROR)
                return None
            AGENT = build_agent(CONFIG, tools)
            ENGINE_TOOLS, ENGINE_ERROR = [t.name for t in tools], None
            log.info(
                "Practice Management agent ready (version=%s, llm_provider=%s, model=%s, engine=%s, engine_tools=%s)",
                CONFIG.agent_version,
                "agent-manager" if CONFIG.use_llm_provider else f"{CONFIG.model_provider}-direct",
                CONFIG.llm_model,
                CONFIG.engine_url,
                ",".join(ENGINE_TOOLS),
            )
    return AGENT


@asynccontextmanager
async def lifespan(_: FastAPI):
    await connect()
    yield


class ChatRequest(BaseModel):
    message: str
    session_id: str | None = None
    context: dict[str, Any] | None = None


class ChatResponse(BaseModel):
    response: str
    session_id: str | None = None
    agent_version: str | None = None


app = FastAPI(title="Practice Management Agent", version="0.1.0", lifespan=lifespan)


@app.get("/health")
def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "agent_version": CONFIG.agent_version,
        "engine_url": CONFIG.engine_url,
        "engine_connected": AGENT is not None,
        "engine_tools": ENGINE_TOOLS,
        "engine_error": ENGINE_ERROR,
    }


@app.post("/chat", response_model=ChatResponse)
async def chat(req: ChatRequest) -> ChatResponse:
    agent = await connect()
    if agent is None:
        raise HTTPException(status_code=503, detail=f"can't reach the context engine: {ENGINE_ERROR}")

    # The checkpointer keys conversation state on thread_id. A caller that omits
    # session_id gets a fresh one, so each such request is its own conversation.
    session_id = req.session_id or str(uuid.uuid4())

    try:
        result = await agent.ainvoke(
            {"messages": [HumanMessage(content=req.message)]},
            config={"configurable": {"thread_id": session_id}},
        )
    except Exception as exc:  # noqa: BLE001
        log.exception("agent invocation failed")
        raise HTTPException(status_code=500, detail="agent invocation failed") from exc

    final = next((m for m in reversed(result.get("messages", [])) if isinstance(m, AIMessage)), None)
    return ChatResponse(
        response=reply_text(final),
        session_id=session_id,
        agent_version=CONFIG.agent_version,
    )
