"""Ask HHM Consulting's context engine as the Practice Management agent, from a terminal.

The same agent the service runs (agent.py), set up by the same environment
variables (config.py), without the web server:

    python cli.py                                                  # chat
    python cli.py "How much did clients pay us in November 2026?"  # one question

Each search the agent makes shows on stderr as it runs, so stdout holds only
the answer.
"""

from __future__ import annotations

import argparse
import asyncio
import contextlib
import sys
import uuid
from typing import Any

from langchain_core.messages import AIMessage, HumanMessage

from agent import build_agent, describe_error, load_engine_tools, reply_text
from config import Config

# Offered when a chat opens: the Practice Management agent's questions in
# ../AGENTS.md, which have known answers.
SAMPLES = (
    "I need a consultant on a client call on Tuesday, December 1, 2026, at 11:15. Who's free?",
    "How much did clients pay us in November 2026?",
    "What client milestones do we have between November 28 and December 7, 2026?",
    "A new prospect wants an operations intro call on the afternoon of Tuesday, December 1, 2026. "
    "Who can take it, and when?",
)

HELP = "Ask a question. /new starts a new conversation; /exit leaves (or Ctrl-D)."


async def ask(agent: Any, question: str, session_id: str) -> str:
    """One turn of the conversation, printing each search to stderr as the model makes it."""
    final = None
    async for update in agent.astream(
        {"messages": [HumanMessage(content=question)]},
        config={"configurable": {"thread_id": session_id}},
        stream_mode="updates",
    ):
        for step in update.values():
            for message in step.get("messages", []) if isinstance(step, dict) else []:
                if isinstance(message, AIMessage):
                    for call in message.tool_calls:
                        args = call["args"]
                        print(f"  ↳ {call['name']}: {args.get('question') or args.get('query') or args}",
                              file=sys.stderr, flush=True)
                    final = message
    return reply_text(final)


async def chat(agent: Any, cfg: Config) -> None:
    with contextlib.suppress(ImportError):
        import readline  # noqa: F401  Line editing for input(), where the platform has it.
    print(f"Practice Management agent · {cfg.llm_model} · {cfg.engine_url}\n")
    print("Try asking:", *(f"  - {sample}" for sample in SAMPLES), sep="\n")
    print(f"\n{HELP}\n")
    session_id = str(uuid.uuid4())
    while True:
        # input() holds up the event loop between questions, which is fine:
        # nothing runs in the background between turns.
        try:
            line = input("you › ").strip()
        except EOFError:
            print()
            return
        if line in ("/exit", "/quit"):
            return
        if line == "/new":
            session_id = str(uuid.uuid4())
            print("  Started a new conversation.\n")
            continue
        if line.startswith("/"):
            print(f"  {HELP}\n")
            continue
        if not line:
            continue
        try:
            reply = await ask(agent, line, session_id)
        except Exception as exc:  # noqa: BLE001  A failed turn, such as the provider's rate limit: the chat goes on.
            print(f"  That question failed: {describe_error(exc)}\n")
            continue
        print(f"\nagent › {reply}\n")


async def run(cfg: Config, question: str) -> int:
    try:
        tools = await load_engine_tools(cfg)
    except Exception as exc:  # noqa: BLE001
        print(f"Can't load the context engine's tools from {cfg.engine_url}: {describe_error(exc)}", file=sys.stderr)
        return 1
    agent = build_agent(cfg, tools)
    if not question:
        await chat(agent, cfg)
        return 0
    try:
        print(await ask(agent, question, str(uuid.uuid4())))
    except Exception as exc:  # noqa: BLE001  The model provider's, such as a wrong key or its rate limit.
        print(f"That question failed: {describe_error(exc)}", file=sys.stderr)
        return 1
    return 0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("question", nargs="*", help="a question to ask; leave out to chat")
    args = parser.parse_args()
    try:
        cfg = Config.from_env()
    except RuntimeError as exc:  # A missing or wrong setting.
        sys.exit(str(exc))
    try:
        sys.exit(asyncio.run(run(cfg, " ".join(args.question))))
    except KeyboardInterrupt:
        print(file=sys.stderr)
        sys.exit(130)


if __name__ == "__main__":
    main()
