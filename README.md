# Vigil

A full-screen display that shows what your agents are doing. It opens with a keyboard shortcut instead of the screensaver and keeps the Mac from sleeping.

[![Vigil demo: agents appear, start subagents, ask a question, finish and fade](assets/demo.gif)](https://arshtanko.github.io/vigil/assets/demo.mp4)

[Watch the full demo](https://arshtanko.github.io/vigil/assets/demo.mp4) (1 min 14 s)

- **⌃⌥L** — open and close, **Esc** — close.
- Hover over an agent — its name and what it is doing appear. Click — its chat opens.
- Scroll or pinch to zoom, drag to move.

It is not a lock: the Mac stays open to anyone who walks up. If you close the lid, it sleeps as usual.

## Launch

You need macOS 13 or newer and Command Line Tools.

```bash
./build.sh
```

```bash
open dist/Vigil.app
```

The icon appears in the menu bar. Also there: choosing a visual, enabling or disabling harnesses, the folder with visuals and adapters, settings, and launch at login.

## Demo

```bash
./vigil demo
```

A little over a minute, full screen: 66 made-up agents appear, start subagents, ask questions, make errors, fade and disappear. The same is in the menu: **Show demo**. To choose a visual: `./vigil demo --visual garden`.

The app uses the system language automatically: Russian, English, German, Spanish, French, Italian, Polish, Portuguese, Turkish, Ukrainian, Japanese, Korean and Chinese. Otherwise, English.

The scene writes files in the Claude Code format to a temporary folder, and then the usual path runs: adapter, tree building, visual. So it also serves as an end-to-end check: `./vigil demo --check` four times a second compares what the visual shows with what is happening in the scene, and `--out demo.mp4` records a video. The screen is free during this, but macOS will ask for permission to record.

## What you see

Built-in adapters watch local session files read-only — no configuration or hooks required:

| harness | where Vigil reads | subagents / forks | click opens |
|---|---|---|---|
| **Claude Code** | `~/.claude/sessions/`, `~/.claude/projects/`, Claude Desktop | subagents (any depth), forks | Claude app, terminal tab, or `claude --resume` |
| **Antigravity** | `~/.gemini/antigravity/conversation_summaries.db` (and `antigravity-cli`), `brain/*/…/transcript.jsonl` | subagents (`parent_conversation_id`) | `antigravity://file/...` or terminal tab |
| **OpenAI Codex** | `~/.codex/state_*.sqlite`, `~/.codex/sessions/`, `session_index.jsonl` | subagents (`thread_spawn_edges`), forks | terminal tab or `codex resume` |
| **OpenCode** | `~/.local/share/opencode/opencode.db` (and legacy `storage/`) | subagents (`parent_id`) | terminal tab or `opencode -s` |
| **Gemini CLI** | `~/.gemini/tmp/*/chats/session-*.jsonl` (and `.json`) | — | terminal tab or `gemini --resume` |
| **Cursor** | Cursor `state.vscdb` (`cursorDiskKV`) and `~/.cursor/chats/` | subagents, forks | `cursor://`, terminal tab, or `cursor-agent --resume` |
| **Cline** | VS Code / Cursor `saoudrizwan.claude-dev/tasks/` and `~/.cline/data/tasks/` | — | `vscode://`, `cursor://`, or `cline task open` |
| **Roo Code** | VS Code / Cursor `rooveterinaryinc.roo-cline/tasks/` | subagent task trees (`parentTaskId`) | `vscode://` or `cursor://` |
| **Goose** | `~/.local/share/goose/sessions/sessions.db` (and legacy `.jsonl`) | subagents (`parent_session_id`) | terminal tab or `goose session -r` |
| **Pi** | `~/.pi/agent/sessions/*/*.jsonl` | forks (`parentSession`) | terminal tab or `pi --session` |
| **GitHub Copilot CLI** | `~/.copilot/session-state/*/events.jsonl` and `workspace.yaml` | subagents (`subagent.started`) | terminal tab or `copilot --resume` |
| **Hermes Agent** | `~/.hermes/state.db` and `profiles/*/state.db` | subagents & forks (`parent_session_id`) | terminal tab or `hermes --resume` |
| **Aider** | running `aider` processes and `<repo>/.aider.chat.history.md` | — | terminal tab or `aider --restore-chat-history` |

A subagent opens the chat of whoever started it. Any built-in adapter can be overridden by placing a custom adapter with the same `id` in `~/Library/Application Support/Vigil/adapters/`.

Built-in visuals: **Nodes**, **Porcelain** and **Garden**.

## Your own visual

A visual is a folder with a web page. The easiest way is to ask your agent to make it: in the menu, **Visual → Ask an agent for a new visual…** copies a ready task with the paths. The agent will read [AGENTS.md](AGENTS.md), create the folder, and check the result itself. The visual will appear in the menu.

Visuals have no network access, so the names of your chats never leave the machine.

## Another agent

Any other agent connects through an adapter: a program in any language that prints the list of agents in JSON format. The format is described in [AGENTS.md](AGENTS.md), and you can also ask an agent to write it. All connected agents are visible on one screen.

The `skills` folder has two skills for Claude Code: `vigil-connect` connects a new agent, `vigil-visual` makes a visual. Copy them to `~/.claude/skills`, and then it's enough to ask: "connect Codex to Vigil".

Unlike a visual, an adapter is an ordinary program with your permissions. Install other people's adapters only if you trust the author.

## Settings

`~/Library/Application Support/Vigil/config.json`:

| field | default | |
|---|---|---|
| `hotkey` | `ctrl+alt+l` | keyboard shortcut |
| `visual` | `nodes` | which visual to show |
| `keepHours` | `3` | how many hours before a finished agent disappears; in the menu, **Remove finished agents** |
| `keepOpen` | `false` | `true` — keep open chats; don't remove them |
| `fadeMinutes` | `20` | how many minutes it takes to fade |
| `disabledAdapters` | `[]` | list of adapter ids to disable; in the menu, **Harnesses** |
| `settings` | `{}` | visual settings: `{"nodes": {…}}` |

## Commands

From the source code — `./vigil`, from the app — `Vigil.app/Contents/MacOS/Vigil`.

```
vigil show                     open or close the screen
vigil agents [--json]          who is working now
vigil demo [--visual id]       made-up agents, full screen
vigil demo --check [--out f]   end-to-end check and video
vigil visuals                  which visuals exist
vigil new visual|adapter <id>  create your own
vigil check <id or folder>     check a visual or adapter
vigil preview <id>             view a visual in the browser
vigil shot <id> --out a.png    visual screenshot
```
