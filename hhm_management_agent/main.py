"""Programmatic entrypoint for the Practice Management agent.

Used as the AM build's run command: ``python main.py``.
"""

from __future__ import annotations

import os

import uvicorn

from app import app


def main() -> None:
    # 8000 is the Agent Manager chat contract's port; AGENT_PORT moves it for a
    # local run beside a context engine that already uses it. Not PORT: the run
    # image Agent Manager builds on sets PORT=8080.
    uvicorn.run(app, host="0.0.0.0", port=int(os.environ.get("AGENT_PORT", "8000")))


if __name__ == "__main__":
    main()
