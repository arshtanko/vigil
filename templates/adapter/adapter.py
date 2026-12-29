#!/usr/bin/env python3
"""Vigil adapter: once a second checks what the agents are doing, and prints the full list if it has changed.

Field descriptions: the "Adapter" section in AGENTS.md. Check: vigil check <id>
"""
import json
import time

STARTED = time.time() - 300


def agents():
    """Replace with reading your agent's data: its logs, database or local API."""
    now = time.time()
    return [
        {"id": "s1", "name": "Example session", "state": "waiting", "project": "demo", "startedAt": STARTED, "alive": True,
         "open": {"url": "https://example.com/chat/s1"}},
        {"id": "s1/a", "parent": "s1", "name": "Example subagent", "state": "working", "detail": "reading files"},
        {"id": "s1/b", "parent": "s1", "name": "Finished a minute ago", "state": "done", "endedAt": round(now / 60) * 60 - 60},
    ]


last = None
while True:
    line = json.dumps({"agents": agents()}, ensure_ascii=False)
    if line != last:
        last = line
        print(line, flush=True)
    time.sleep(1)
