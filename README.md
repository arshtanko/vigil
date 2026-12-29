# Vigil

A full-screen display that shows what your agents are doing. It opens with a keyboard shortcut instead of the screensaver and keeps the Mac from sleeping.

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

The icon appears in the menu bar. Also there: choosing a visual, the folder with visuals and adapters, settings, and launch at login.

## Demo

```bash
./vigil demo
```

A little over a minute, full screen: 66 made-up agents appear, start subagents, ask questions, make errors, fade and disappear. The same is in the menu: **Show demo**. To choose a visual: `./vigil demo --visual garden`.

The app uses the system language automatically: Russian, English, German, Spanish, French, Italian, Polish, Portuguese, Turkish, Ukrainian, Japanese, Korean and Chinese. Otherwise, English.

The scene writes files in the Claude Code format to a temporary folder, and then the usual path runs: adapter, tree building, visual. So it also serves as an end-to-end check: `./vigil demo --check` four times a second compares what the visual shows with what is happening in the scene, and `--out demo.mp4` records a video. The screen is free during this, but macOS will ask for permission to record.

## What you see

Claude Code is built in right now: chats from the Claude app, sessions in the terminal, and their subagents at any depth. Vigil only reads Claude Code's files on this Mac; you don't need to configure anything.

A click leads to:

| where the agent runs | what opens |
|---|---|
| Claude app | this chat |
| iTerm2 or Terminal | the tab with this session; the first time, macOS will ask for permission |
| another terminal or editor | the app itself, without choosing a tab |
| closed session from a terminal | new window with `claude --resume` |
| subagent | the chat of whoever started it |

## Your own visual

A visual is a folder with a web page. The easiest way is to ask your agent to make it: in the menu, **Visual → Ask an agent for a new visual…** copies a ready task with the paths. The agent will read [AGENTS.md](AGENTS.md), create the folder, and check the result itself. The visual will appear in the menu.

Visuals have no network access, so the names of your chats never leave the machine.

## Another agent

Codex, Antigravity, OpenCode and any other agent connect through an adapter: a program in any language that prints the list of agents in JSON format. The format is described in [AGENTS.md](AGENTS.md), and you can also ask an agent to write it. All connected agents are visible on one screen.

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
