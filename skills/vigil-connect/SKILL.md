---
name: vigil-connect
description: Connects one more AI agent (Windsurf, Zed, Devin, or your own) to the Vigil screen by writing and checking an adapter. Use when asked to "connect X to Vigil", "show my agents on the Vigil screen", "write a Vigil adapter", or «подключи X к Vigil», «покажи моих агентов на экране Vigil», «напиши адаптер Vigil». Not needed for harnesses that are already built in (Claude Code, Antigravity, Codex, OpenCode, Gemini CLI, Cursor, Cline, Roo Code, Goose, Pi, Copilot CLI, Hermes, Aider) unless you want to replace one with a custom adapter. For the screen's look, use vigil-visual.
---

# Connect an agent to Vigil

Vigil shows the work of AI agents full screen. An agent connects through an adapter: a small program that checks once a second what the agent is doing and prints a list. You don't need to change Vigil's own code.

## 1. Find the instructions

```bash
V="$HOME/Library/Application Support/Vigil/vigil"; "$V" guide
```

Read the "Adapter" section: it has all the fields and rules, and they are not repeated here. If the file is missing, Vigil has never been launched: ask the person to open the app.

## 2. Work out where the data comes from

First look at real files, then write code. The format of such programs changes, so don't rely on memory.

- Sessions are usually in the home folder: `~/.codex/sessions`, `~/.gemini/antigravity`, `~/.local/share/opencode`. If not there, search in `~/Library/Application Support`.
- Ask the person to run the agent, or run it yourself with a short task, and watch which files change while it thinks, works, asks for permission and finishes.
- For each of the four cases, find a sign in the data. If you can't find a sign, don't make up a state; tell the person.

Read only what you need for the name, state and links. Don't open files with keys or tokens. Don't change the agent's settings: if you can't do without a hook, ask first.

## 3. Write the adapter

```bash
"$V" new adapter my-agent
```

The command creates the folder `~/Library/Application Support/Vigil/adapters/my-agent` with a working Python example. Replace the `agents()` function in it.

The most common mistakes:

- **Finished or waiting.** `asking` — only if the agent is stopped by a question or a permission request. Turn finished — `done`. Turn finished, but a build or a subagent is still running in the background — `waiting`.
- **When it finished.** `endedAt` is the time of the last message. The file's date is not suitable: programs update it when the chat is merely opened.
- **The process died.** The log of a closed or crashed session may stop at "working". Check whether the process is still alive.
- **Subagent or fork.** Whoever the agent started itself — `parent`. A copy of a chat that the person works on separately — `fork`, with the `id` of the original chat in it. Look in the session data for a field that links to the original. If there is no such field, don't guess from the name; leave the chat independent. Don't set both: with `parent`, `fork` is ignored.
- **Prefixes in ids.** Give `id`, `parent` and `fork` exactly as the agent stores them. Vigil adds the adapter's name itself; if you add it too, the links break.
- **Where a click leads.** Best is an app link, then a terminal tab (`pid`), and as a last resort a resume command (`run`).

## 4. Check

```bash
"$V" check my-agent
"$V" agents
```

Done when:

- `check` passes without errors;
- with the agent running, `agents` shows it with the correct name and state, and the state changes when it starts working, asks, and finishes;
- a closed session is shown as `done` with an old `endedAt`, not as running.

At the end, tell the person which states you saw on the live agent and which you could not check. The adapter will be picked up the next time the screen is opened.
